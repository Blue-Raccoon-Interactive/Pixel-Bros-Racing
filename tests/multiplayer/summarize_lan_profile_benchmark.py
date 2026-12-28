"""Resume as amostras brutas do benchmark LAN sem dependências externas."""

import argparse
import json
from math import dist
from pathlib import Path


def distribution(values):
    ordered = sorted(values)
    if not ordered:
        return {}

    def percentile(q):
        index = (len(ordered) - 1) * q
        lower = int(index)
        upper = min(lower + 1, len(ordered) - 1)
        return round(ordered[lower] + (index - lower) * (ordered[upper] - ordered[lower]), 3)

    return {"n": len(ordered), "min": percentile(0), "p50": percentile(0.50),
            "p95": percentile(0.95), "max": percentile(1)}


def replica_metrics(traces):
    arrivals, server_gaps, jitter, steps, turn, velocity_changes = ([] for _ in range(6))
    frame_speed_error, freezes = [], []
    moving_frames = exhausted_frames = still_frames = 0
    for trace in traces:
        for host_gap, arrival, displacement, angle, delta_v in trace["received"]:
            arrivals.append(arrival / 1000)
            server_gaps.append(host_gap / 1000)
            jitter.append(abs(arrival - host_gap) / 1000)
            steps.append(displacement)
            turn.append(abs(angle))
            velocity_changes.append(delta_v)
        freeze = 0.0
        for previous, current in zip(trace["frames"], trace["frames"][1:]):
            dt = (current[0] - previous[0]) / 1000
            if dt <= 0 or min(current[3], previous[3]) < 50:
                if freeze:
                    freezes.append(freeze)
                    freeze = 0.0
                continue
            displacement = dist(previous[1:3], current[1:3])
            moving_frames += 1
            exhausted_frames += current[4]
            frame_speed_error.append(abs(displacement * 1000 / dt - (current[3] + previous[3]) / 2))
            if displacement < 0.01:
                still_frames += 1
                freeze += dt
            elif freeze:
                freezes.append(freeze)
                freeze = 0.0
        if freeze:
            freezes.append(freeze)
    return {
        "moving_frames": moving_frames,
        "exhausted_pct": round(100 * exhausted_frames / max(1, moving_frames), 2),
        "still_pct": round(100 * still_frames / max(1, moving_frames), 2),
        "freeze_ms": distribution(freezes),
        "visible_speed_error_px_s": distribution(frame_speed_error),
        "arrival_gap_ms": distribution(arrivals), "server_gap_ms": distribution(server_gaps),
        "server_gaps_below_5_ms_pct": round(100 * sum(gap < 5 for gap in server_gaps)
                                             / max(1, len(server_gaps)), 2),
        "arrival_jitter_ms": distribution(jitter), "snapshot_step_px": distribution(steps),
        "snapshot_angle_rad": distribution(turn), "snapshot_delta_speed_px_s": distribution(velocity_changes),
    }


def summarize(data):
    windows = data["segments"]
    result = {
        "latency": {peer: {"kart": distribution(row[0] for row in samples),
                           "camera": distribution(row[1] for row in samples),
                           "extra_camera": distribution(row[1] - row[0] for row in samples)}
                    for peer, samples in data.get("latency", {}).items()},
        "cpu_one_core_pct": {
            "host": distribution(window["cpu"][0] for window in windows),
            "group": distribution(sum(window["cpu"]) for window in windows),
        },
        "traffic_udp_kb_s": {direction: distribution(window["network"].get(f"{direction} bytes", 0)
                                                      / window["seconds"] / 1000 for window in windows)
                             for direction in ("up", "down")},
        "traffic_udp_total_kb_s": distribution((window["network"].get("up bytes", 0)
                                                 + window["network"].get("down bytes", 0))
                                                / window["seconds"] / 1000 for window in windows),
        "datagrams": {kind: sum(window["network"].get(f"{direction} {kind}", 0) for direction in ("up", "down")
                               for window in windows) for kind in ("packets", "dropped")},
        "host_physics_hz": distribution(window["host"]["physics_ticks"] * 1e6 / window["host"]["elapsed_us"]
                                         for window in windows),
        "host_frame_ms": distribution((b - a) / 1000 for window in windows
                                      for a, b in zip(window["host"]["frames"], window["host"]["frames"][1:])),
        "stability": data["stability"],
    }
    for kart in ("local", "remote"):
        result[kart] = replica_metrics(window["client"]["karts"][kart] for window in windows)
        result[kart]["received_hz"] = distribution(
            (1 + len(window["client"]["karts"][kart]["received"])) * 1e6 / window["client"]["elapsed_us"]
            for window in windows if window["client"]["karts"][kart]["received"])
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    data = {}
    for path in sorted(args.directory.glob("*.json")):
        content = json.loads(path.read_text(encoding="utf-8"))
        if "segments" in content and "profile" in content:
            data[path.stem] = summarize(content)
    print(json.dumps(data, indent=2))


if __name__ == "__main__":
    main()
