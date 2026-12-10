@tool
extends EditorScript

func _run():
	var items_dir = "res://assets/sprites/items/"
	
	var items = {
		"caixa_de_itens": Color(1, 0.5, 0, 1),      # Laranja - caixa misteriosa
		"itens_caixa_Chupeta_com_Mel": Color(1, 1, 0, 1),  # Amarelo - mel/powerup
		"slot_com_Item_Chupeta_com_Mel": Color(0, 1, 0, 1),  # Verde - slot com item
		"itens_caixa_Chupeta_Caixa_Abrindo": Color(1, 0, 0, 1),  # Vermelho - caixa abrindo
		"slot_vazio": Color(0.5, 0.5, 0.5, 1),  # Cinza - slot vazio
	}
	
	for name in items.keys():
		var img = Image.create(64, 64, false, Image.FORMAT_RGBA8)
		var color = items[name]
		
		# Desenha um quadrado com borda
		for y in range(64):
			for x in range(64):
				if x < 4 or x > 59 or y < 4 or y > 59:
					img.set_pixel(x, y, color)
				else:
					img.set_pixel(x, y, color * 0.6)
		
		img.save_png(items_dir + name + ".png")
		print("Gerado: " + items_dir + name + ".png")
	
	print("Todas as texturas foram geradas!")
