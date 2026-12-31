class_name WadReader
extends RefCounted

## Leitor de mapas clássicos Doom e Hexen a partir de arquivos IWAD/PWAD.
## Retorna os dados geométricos em Dictionary/PackedVector2Array.
## Não interpreta ainda GL nodes, UDMF, texturas ou comportamento ACS.

const WAD_HEADER_SIZE := 12
const DIRECTORY_ENTRY_SIZE := 16
const MAX_MAP_LUMPS := 32

var _file: FileAccess
var _lumps: Array[Dictionary] = []
var _wad_path: String = ""
var _wad_type: String = ""


func open_wad(path: String) -> bool:
	close_wad()
	_lumps.clear()
	_wad_path = path

	_file = FileAccess.open(path, FileAccess.READ)
	if _file == null:
		push_error("WadReader: não foi possível abrir o WAD: " + path)
		return false

	if _file.get_length() < WAD_HEADER_SIZE:
		push_error("WadReader: arquivo WAD menor que o cabeçalho.")
		close_wad()
		return false

	var header := _file.get_buffer(WAD_HEADER_SIZE)
	if header.size() != WAD_HEADER_SIZE:
		push_error("WadReader: cabeçalho incompleto.")
		close_wad()
		return false

	_wad_type = header.slice(0, 4).get_string_from_ascii()
	if _wad_type != "IWAD" and _wad_type != "PWAD":
		push_error("WadReader: arquivo não é um IWAD ou PWAD válido.")
		close_wad()
		return false

	var num_lumps := header.decode_s32(4)
	var directory_offset := header.decode_s32(8)
	var file_length := _file.get_length()

	if num_lumps < 0 or directory_offset < WAD_HEADER_SIZE:
		push_error("WadReader: cabeçalho contém contagem ou posição de diretório inválida.")
		close_wad()
		return false

	if directory_offset > file_length or num_lumps > int((file_length - directory_offset) / DIRECTORY_ENTRY_SIZE):
		push_error("WadReader: diretório WAD está fora dos limites do arquivo.")
		close_wad()
		return false

	var directory_size := num_lumps * DIRECTORY_ENTRY_SIZE
	if directory_offset > file_length or directory_size > file_length - directory_offset:
		push_error("WadReader: diretório WAD está fora dos limites do arquivo.")
		close_wad()
		return false

	_file.seek(directory_offset)
	var directory_data := _file.get_buffer(directory_size)
	if directory_data.size() != directory_size:
		push_error("WadReader: não foi possível ler o diretório completo.")
		close_wad()
		return false

	for i in range(num_lumps):
		var base := i * DIRECTORY_ENTRY_SIZE
		var offset := directory_data.decode_s32(base)
		var size := directory_data.decode_s32(base + 4)

		if offset < 0 or size < 0 or offset > file_length or size > file_length - offset:
			push_error("WadReader: lump %d possui intervalo inválido." % i)
			close_wad()
			return false

		var name_bytes := directory_data.slice(base + 8, base + 16)
		var null_index := name_bytes.find(0)
		if null_index >= 0:
			name_bytes = name_bytes.slice(0, null_index)

		_lumps.append({
			"name": name_bytes.get_string_from_ascii().to_upper(),
			"offset": offset,
			"size": size,
			"index": i
		})

	return true


func close_wad() -> void:
	if _file != null:
		_file.close()
	_file = null
	_lumps.clear()
	_wad_path = ""
	_wad_type = ""


func is_open() -> bool:
	return _file != null and is_instance_valid(_file)


func get_wad_type() -> String:
	return _wad_type


func get_wad_path() -> String:
	return _wad_path


func get_lump_count() -> int:
	return _lumps.size()


func get_lump_info(index: int) -> Dictionary:
	if index < 0 or index >= _lumps.size():
		return {}
	return _lumps[index].duplicate()


func read_lump(name: String, occurrence: int = 0) -> PackedByteArray:
	var wanted := name.strip_edges().to_upper()
	var found := 0
	for lump in _lumps:
		if lump["name"] != wanted:
			continue
		if found == occurrence:
			return _read_lump(lump)
		found += 1
	return PackedByteArray()


func get_lump_names() -> PackedStringArray:
	var names := PackedStringArray()
	for lump in _lumps:
		names.append(lump["name"])
	return names


func find_first_map_name() -> String:
	for i in range(_lumps.size() - 1):
		if _lumps[i + 1]["name"] != "THINGS":
			continue

		var candidate := _collect_map_lumps(i)
		if candidate.has("LINEDEFS") and candidate.has("VERTEXES") and candidate.has("SECTORS"):
			return _lumps[i]["name"]

	return ""


func get_map_names() -> PackedStringArray:
	var result := PackedStringArray()
	for i in range(_lumps.size() - 1):
		if _lumps[i + 1]["name"] != "THINGS":
			continue
		var candidate := _collect_map_lumps(i)
		if candidate.has("LINEDEFS") and candidate.has("VERTEXES") and candidate.has("SECTORS"):
			result.append(_lumps[i]["name"])
	return result


func load_first_map() -> Dictionary:
	var first_map := find_first_map_name()
	if first_map.is_empty():
		push_error("WadReader: nenhum mapa clássico Doom/Hexen encontrado.")
		return {}
	return load_map(first_map)


func load_map(map_name: String) -> Dictionary:
	if not is_open():
		push_error("WadReader: abra um WAD antes de carregar um mapa.")
		return {}

	var target := map_name.strip_edges().to_upper()
	if target.is_empty():
		push_error("WadReader: nome de mapa vazio.")
		return {}

	var map_index := -1
	for i in range(_lumps.size()):
		if _lumps[i]["name"] == target and _is_map_marker(i):
			map_index = i
			break

	if map_index == -1:
		push_error("WadReader: mapa não encontrado: " + target)
		return {}

	var map_lumps := _collect_map_lumps(map_index)
	for required in ["THINGS", "LINEDEFS", "SIDEDEFS", "VERTEXES", "SEGS", "SSECTORS", "NODES", "SECTORS", "REJECT", "BLOCKMAP"]:
		if not map_lumps.has(required):
			push_error("WadReader: mapa %s não possui o lump %s." % [target, required])
			return {}

	var is_hexen := map_lumps.has("BEHAVIOR")
	var record_sizes := {
		"THINGS": 20 if is_hexen else 10,
		"LINEDEFS": 16 if is_hexen else 14,
		"SIDEDEFS": 30,
		"VERTEXES": 4,
		"SEGS": 12,
		"SSECTORS": 4,
		"NODES": 28,
		"SECTORS": 26
	}
	var map_data := {
		"name": target,
		"format": "hexen" if is_hexen else "doom",
		"is_hexen": is_hexen,
		"vertices": PackedVector2Array(),
		"linedefs": [],
		"sidedefs": [],
		"sectors": [],
		"things": [],
		"segs": [],
		"ssectors": [],
		"nodes": [],
		"blockmap": {},
		"reject": PackedByteArray(),
		"validation": {"valid": true, "warnings": []}
	}

	for lump_name in record_sizes:
		var lump_size: int = map_lumps[lump_name]["size"]
		var expected_size: int = record_sizes[lump_name]
		if lump_size % expected_size != 0:
			map_data["validation"]["warnings"].append(
				"%s possui %d bytes; tamanho de registro esperado: múltiplo de %d." % [lump_name, lump_size, expected_size]
			)

	_parse_vertices(map_lumps["VERTEXES"], map_data)
	_parse_sectors(map_lumps["SECTORS"], map_data)
	_parse_sidedefs(map_lumps["SIDEDEFS"], map_data)
	_parse_linedefs(map_lumps["LINEDEFS"], is_hexen, map_data)
	_parse_things(map_lumps["THINGS"], is_hexen, map_data)

	if map_lumps.has("SEGS"):
		_parse_segs(map_lumps["SEGS"], map_data)
	if map_lumps.has("SSECTORS"):
		_parse_ssectors(map_lumps["SSECTORS"], map_data)
	if map_lumps.has("NODES"):
		_parse_nodes(map_lumps["NODES"], map_data)
	if map_lumps.has("BLOCKMAP"):
		_parse_blockmap(map_lumps["BLOCKMAP"], map_data)
	if map_lumps.has("REJECT"):
		map_data["reject"] = _read_lump(map_lumps["REJECT"])

	_resolve_subsector_sectors(map_data)
	_validate_map(map_data)
	map_data["counts"] = {
		"vertices": map_data["vertices"].size(),
		"linedefs": map_data["linedefs"].size(),
		"sidedefs": map_data["sidedefs"].size(),
		"sectors": map_data["sectors"].size(),
		"things": map_data["things"].size(),
		"segs": map_data["segs"].size(),
		"ssectors": map_data["ssectors"].size(),
		"nodes": map_data["nodes"].size()
	}
	return map_data


func _is_map_marker(index: int) -> bool:
	if index < 0 or index + 1 >= _lumps.size():
		return false
	if _lumps[index + 1]["name"] != "THINGS":
		return false
	var candidate := _collect_map_lumps(index)
	return candidate.has("LINEDEFS") and candidate.has("VERTEXES")


func _collect_map_lumps(map_index: int) -> Dictionary:
	var result := {}
	var known := [
		"THINGS", "LINEDEFS", "SIDEDEFS", "VERTEXES", "SEGS",
		"SSECTORS", "NODES", "SECTORS", "REJECT", "BLOCKMAP",
		"BEHAVIOR", "SCRIPTS", "DIALOGUE", "ZNODES", "LEAFS",
		"LIGHTS", "MACROS"
	]

	for i in range(map_index + 1, mini(map_index + 1 + MAX_MAP_LUMPS, _lumps.size())):
		var lump: Dictionary = _lumps[i]
		var lump_name: String = lump["name"]
		if not known.has(lump_name):
			break
		if result.has(lump_name):
			break
		result[lump_name] = lump

	return result


func _read_lump(info: Dictionary) -> PackedByteArray:
	if not is_open():
		return PackedByteArray()
	var size: int = info["size"]
	_file.seek(info["offset"])
	var data := _file.get_buffer(size)
	if data.size() != size:
		push_error("WadReader: leitura incompleta do lump " + str(info["name"]))
		return PackedByteArray()
	return data


func _has_record_size(data: PackedByteArray, record_size: int, lump_name: String) -> bool:
	if record_size <= 0 or data.size() % record_size != 0:
		push_warning("WadReader: tamanho do lump %s não é múltiplo de %d." % [lump_name, record_size])
		return false
	return true


func _parse_vertices(info: Dictionary, output: Dictionary) -> void:
	var data := _read_lump(info)
	if not _has_record_size(data, 4, "VERTEXES"):
		return
	var vertices := PackedVector2Array()
	for offset in range(0, data.size(), 4):
		vertices.append(Vector2(data.decode_s16(offset), -data.decode_s16(offset + 2)))
	output["vertices"] = vertices


func _parse_sectors(info: Dictionary, output: Dictionary) -> void:
	var data := _read_lump(info)
	if not _has_record_size(data, 26, "SECTORS"):
		return
	for offset in range(0, data.size(), 26):
		output["sectors"].append({
			"floor": float(data.decode_s16(offset)),
			"ceil": float(data.decode_s16(offset + 2)),
			"floor_tex": _decode_name(data, offset + 4),
			"ceil_tex": _decode_name(data, offset + 12),
			"light": data.decode_s16(offset + 20),
			"special": data.decode_u16(offset + 22),
			"tag": data.decode_s16(offset + 24)
		})


func _parse_sidedefs(info: Dictionary, output: Dictionary) -> void:
	var data := _read_lump(info)
	if not _has_record_size(data, 30, "SIDEDEFS"):
		return
	for offset in range(0, data.size(), 30):
		output["sidedefs"].append({
			"x_off": data.decode_s16(offset),
			"y_off": data.decode_s16(offset + 2),
			"upper_tex": _decode_name(data, offset + 4),
			"lower_tex": _decode_name(data, offset + 12),
			"mid_tex": _decode_name(data, offset + 20),
			"sector": data.decode_s16(offset + 28)
		})


func _parse_linedefs(info: Dictionary, is_hexen: bool, output: Dictionary) -> void:
	var data := _read_lump(info)
	var record_size := 16 if is_hexen else 14
	if not _has_record_size(data, record_size, "LINEDEFS"):
		return

	for offset in range(0, data.size(), record_size):
		if is_hexen:
			var args := PackedByteArray()
			for arg_index in range(5):
				args.append(data.decode_u8(offset + 7 + arg_index))
			output["linedefs"].append({
				"start": data.decode_u16(offset),
				"end": data.decode_u16(offset + 2),
				"flags": data.decode_u16(offset + 4),
				"special": data.decode_u8(offset + 6),
				"args": args,
				"front_sidedef": data.decode_s16(offset + 12),
				"back_sidedef": data.decode_s16(offset + 14)
			})
		else:
			output["linedefs"].append({
				"start": data.decode_u16(offset),
				"end": data.decode_u16(offset + 2),
				"flags": data.decode_u16(offset + 4),
				"special": data.decode_u16(offset + 6),
				"tag": data.decode_s16(offset + 8),
				"front_sidedef": data.decode_s16(offset + 10),
				"back_sidedef": data.decode_s16(offset + 12)
			})


func _parse_things(info: Dictionary, is_hexen: bool, output: Dictionary) -> void:
	var data := _read_lump(info)
	var record_size := 20 if is_hexen else 10
	if not _has_record_size(data, record_size, "THINGS"):
		return

	for offset in range(0, data.size(), record_size):
		if is_hexen:
			var args := PackedByteArray()
			for arg_index in range(5):
				args.append(data.decode_u8(offset + 15 + arg_index))
			output["things"].append({
				"tid": data.decode_u16(offset),
				"pos": Vector2(data.decode_s16(offset + 2), -data.decode_s16(offset + 4)),
				"z": float(data.decode_s16(offset + 6)),
				"angle": data.decode_u16(offset + 8),
				"type": data.decode_u16(offset + 10),
				"flags": data.decode_u16(offset + 12),
				"special": data.decode_u8(offset + 14),
				"args": args
			})
		else:
			output["things"].append({
				"tid": 0,
				"pos": Vector2(data.decode_s16(offset), -data.decode_s16(offset + 2)),
				"z": 0.0,
				"angle": data.decode_u16(offset + 4),
				"type": data.decode_u16(offset + 6),
				"flags": data.decode_u16(offset + 8),
				"special": 0,
				"args": PackedByteArray()
			})


func _parse_segs(info: Dictionary, output: Dictionary) -> void:
	var data := _read_lump(info)
	if not _has_record_size(data, 12, "SEGS"):
		return
	for offset in range(0, data.size(), 12):
		output["segs"].append({
			"start": data.decode_u16(offset),
			"end": data.decode_u16(offset + 2),
			"angle": data.decode_u16(offset + 4),
			"linedef": data.decode_u16(offset + 6),
			"side": data.decode_u16(offset + 8),
			"offset": data.decode_u16(offset + 10)
		})


func _parse_ssectors(info: Dictionary, output: Dictionary) -> void:
	var data := _read_lump(info)
	if not _has_record_size(data, 4, "SSECTORS"):
		return
	for offset in range(0, data.size(), 4):
		output["ssectors"].append({
			"count": data.decode_u16(offset),
			"first": data.decode_u16(offset + 2)
		})


func _parse_nodes(info: Dictionary, output: Dictionary) -> void:
	var data := _read_lump(info)
	if data.size() >= 4:
		var signature := data.slice(0, 4).get_string_from_ascii()
		if signature in ["XNOD", "ZNOD", "XGLN", "ZGLN"]:
			output["nodes_format"] = signature
			output["nodes_supported"] = false
			output["validation"]["warnings"].append("NODES usa nós estendidos %s; decodificação ainda não implementada." % signature)
			return

	if not _has_record_size(data, 28, "NODES"):
		return

	output["nodes_supported"] = true
	for offset in range(0, data.size(), 28):
		var right_box := PackedInt32Array()
		var left_box := PackedInt32Array()
		for i in range(4):
			right_box.append(data.decode_s16(offset + 8 + i * 2))
			left_box.append(data.decode_s16(offset + 16 + i * 2))
		output["nodes"].append({
			"x": float(data.decode_s16(offset)),
			"y": float(data.decode_s16(offset + 2)),
			"dx": float(data.decode_s16(offset + 4)),
			"dy": float(data.decode_s16(offset + 6)),
			"right_bbox": right_box,
			"left_bbox": left_box,
			"right_child": data.decode_u16(offset + 24),
			"left_child": data.decode_u16(offset + 26),
			"right_is_subsector": (data.decode_u16(offset + 24) & 0x8000) != 0,
			"left_is_subsector": (data.decode_u16(offset + 26) & 0x8000) != 0,
			"right_child_index": data.decode_u16(offset + 24) & 0x7FFF,
			"left_child_index": data.decode_u16(offset + 26) & 0x7FFF
		})


func _parse_blockmap(info: Dictionary, output: Dictionary) -> void:
	var data := _read_lump(info)
	if data.size() < 8 or data.size() % 2 != 0:
		output["validation"]["warnings"].append("BLOCKMAP possui tamanho inválido.")
		return

	var origin := Vector2(data.decode_s16(0), -data.decode_s16(2))
	var width := data.decode_u16(4)
	var height := data.decode_u16(6)
	var cell_count := width * height
	if width == 0 or height == 0 or 8 + cell_count * 2 > data.size():
		output["validation"]["warnings"].append("Cabeçalho ou tabela de offsets do BLOCKMAP inválida.")
		return

	var cells: Array = []
	for cell_index in range(cell_count):
		var word_offset := data.decode_u16(8 + cell_index * 2)
		var byte_offset := word_offset * 2
		var line_indices: Array[int] = []
		if byte_offset < 8 + cell_count * 2 or byte_offset + 2 > data.size():
			output["validation"]["warnings"].append("BLOCKMAP contém offset de célula fora do lump.")
			cells.append(line_indices)
			continue

		var cursor := byte_offset + 2 # Cada lista começa com uma palavra dummy.
		var terminated := false
		while cursor + 2 <= data.size():
			var line_index := data.decode_u16(cursor)
			cursor += 2
			if line_index == 65535:
				terminated = true
				break
			line_indices.append(line_index)
		if not terminated:
			output["validation"]["warnings"].append("Lista de BLOCKMAP sem terminador 0xFFFF.")
		cells.append(line_indices)

	output["blockmap"] = {
		"origin": origin,
		"width": width,
		"height": height,
		"cells": cells
	}


func _resolve_subsector_sectors(data: Dictionary) -> void:
	var segs: Array = data["segs"]
	var linedefs: Array = data["linedefs"]
	var sidedefs: Array = data["sidedefs"]
	for i in range(data["ssectors"].size()):
		var subsector: Dictionary = data["ssectors"][i]
		var first_seg: int = subsector["first"]
		var seg_count: int = subsector["count"]
		var resolved_sector := -1
		if seg_count > 0 and first_seg < segs.size():
			var seg: Dictionary = segs[first_seg]
			var line_index: int = seg["linedef"]
			if line_index >= 0 and line_index < linedefs.size():
				var line: Dictionary = linedefs[line_index]
				var side_index: int = line["front_sidedef"] if seg["side"] == 0 else line["back_sidedef"]
				if side_index >= 0 and side_index < sidedefs.size():
					resolved_sector = sidedefs[side_index]["sector"]
		subsector["sector"] = resolved_sector
		data["ssectors"][i] = subsector


func _validate_map(data: Dictionary) -> void:
	var warnings: Array = data["validation"]["warnings"]
	var vertices: PackedVector2Array = data["vertices"]
	var sidedefs: Array = data["sidedefs"]
	var sectors: Array = data["sectors"]
	var linedefs: Array = data["linedefs"]
	var segs: Array = data["segs"]
	var ssectors: Array = data["ssectors"]

	for i in range(linedefs.size()):
		var line: Dictionary = linedefs[i]
		if line["start"] >= vertices.size() or line["end"] >= vertices.size():
			warnings.append("LINEDEFS[%d] referencia vértice inexistente." % i)
		if line["front_sidedef"] < 0 or line["front_sidedef"] >= sidedefs.size():
			warnings.append("LINEDEFS[%d] possui sidedef frontal inválido." % i)
		if line["back_sidedef"] != -1 and (line["back_sidedef"] < 0 or line["back_sidedef"] >= sidedefs.size()):
			warnings.append("LINEDEFS[%d] possui sidedef traseiro inválido." % i)

	for i in range(sidedefs.size()):
		var side: Dictionary = sidedefs[i]
		if side["sector"] < 0 or side["sector"] >= sectors.size():
			warnings.append("SIDEDEFS[%d] referencia setor inexistente." % i)

	for i in range(segs.size()):
		var seg: Dictionary = segs[i]
		if seg["start"] >= vertices.size() or seg["end"] >= vertices.size():
			warnings.append("SEGS[%d] referencia vértice inexistente." % i)
		if seg["linedef"] < 0 or seg["linedef"] >= linedefs.size():
			warnings.append("SEGS[%d] referencia linedef inexistente." % i)

	for i in range(ssectors.size()):
		var sub: Dictionary = ssectors[i]
		if sub["first"] + sub["count"] > segs.size():
			warnings.append("SSECTORS[%d] ultrapassa o conjunto de SEGS." % i)
		if sub.get("sector", -1) < 0 or sub.get("sector", -1) >= sectors.size():
			warnings.append("SSECTORS[%d] não pôde ser associado a um setor." % i)

	for i in range(data["nodes"].size()):
		var node: Dictionary = data["nodes"][i]
		if node["right_is_subsector"]:
			if node["right_child_index"] >= ssectors.size():
				warnings.append("NODES[%d] referencia subsector direito inexistente." % i)
		elif node["right_child_index"] >= data["nodes"].size():
			warnings.append("NODES[%d] referencia nó direito inexistente." % i)
		if node["left_is_subsector"]:
			if node["left_child_index"] >= ssectors.size():
				warnings.append("NODES[%d] referencia subsector esquerdo inexistente." % i)
		elif node["left_child_index"] >= data["nodes"].size():
			warnings.append("NODES[%d] referencia nó esquerdo inexistente." % i)

	var blockmap: Dictionary = data["blockmap"]
	for cell in blockmap.get("cells", []):
		for line_index in cell:
			if line_index >= linedefs.size():
				warnings.append("BLOCKMAP referencia linedef inexistente.")
				break

	data["validation"]["valid"] = warnings.is_empty()


func _decode_name(data: PackedByteArray, offset: int) -> String:
	var bytes := data.slice(offset, offset + 8)
	var null_index := bytes.find(0)
	if null_index >= 0:
		bytes = bytes.slice(0, null_index)
	return bytes.get_string_from_ascii().to_upper()
