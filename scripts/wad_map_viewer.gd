extends Node2D

## Cena de entrada do visualizador. O WAD precisa estar dentro do projeto Godot
## ou em um caminho res:// / user:// acessível.

@export_file("*.wad") var wad_path := "res://DOOM2.WAD"
@export var map_name := "MAP01"

@onready var map_renderer: WadMapRenderer = $MapRenderer

var wad_reader: WadReader


func _ready() -> void:
	wad_reader = WadReader.new()
	_load_map()


func _load_map() -> void:
	if wad_path.is_empty():
		push_error("WadMapViewer: configure wad_path no Inspector.")
		return

	if not wad_reader.open_wad(wad_path):
		push_error("WadMapViewer: não foi possível abrir " + wad_path)
		return

	var loaded_map: Dictionary
	if map_name.strip_edges().is_empty():
		loaded_map = wad_reader.load_first_map()
	else:
		loaded_map = wad_reader.load_map(map_name)

	if loaded_map.is_empty():
		push_error("WadMapViewer: falha ao carregar o mapa " + map_name)
		return

	map_renderer.set_map_data(loaded_map)
	print(
		"WAD carregado: ", wad_path,
		" | mapa: ", loaded_map.get("name", ""),
		" | vértices: ", loaded_map.get("vertices", PackedVector2Array()).size(),
		" | linedefs: ", loaded_map.get("linedefs", []).size()
	)


func _exit_tree() -> void:
	if wad_reader != null:
		wad_reader.close_wad()
