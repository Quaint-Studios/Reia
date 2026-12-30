# Usage:
# godot --headless --debug --ignore-error-breaks --path godot -s res://tests/ci_script_audit.gd
# Optional args (after --): [--scripts-only] [--fail-on-warnings] [res://...]
extends SceneTree

const FLAG_SCRIPTS_ONLY: String = "--scripts-only"
const FLAG_FAIL_ON_WARNINGS: String = "--fail-on-warnings"
const DEFAULT_TARGET: String = "res://"
const EXT_SCRIPT: String = ".gd"
const EXT_SCENE: String = ".tscn"
const EXT_RESOURCE: String = ".tres"
const SKIP_DIRS: PackedStringArray = ["addons", "build"]

var _checked_scripts: int = 0
var _checked_scenes: int = 0
var _failures: Array[String] = []
var _warnings: Array[String] = []
var _broken_paths: Dictionary[String, bool] = { }
var _logger: AuditLogger = null


func _initialize() -> void:
	var scripts_only: bool = false
	var fail_on_warnings: bool = false
	var targets: Array[String] = []
	var user_args: PackedStringArray = OS.get_cmdline_user_args()

	for arg: String in user_args:
		if arg == FLAG_SCRIPTS_ONLY:
			scripts_only = true
		elif arg == FLAG_FAIL_ON_WARNINGS:
			fail_on_warnings = true
		elif arg.begins_with(DEFAULT_TARGET):
			targets.append(arg)
		else:
			_failures.append("Unsupported argument: %s" % arg)

	if not _failures.is_empty():
		var arg_exit_code: int = _print_results(fail_on_warnings)
		quit(arg_exit_code)
		return

	if targets.is_empty():
		targets.append(DEFAULT_TARGET)

	var collected: Array[String] = []
	for target: String in targets:
		_collect_target(target, scripts_only, collected)

	var paths: Array[String] = _order_paths(collected)

	_logger = AuditLogger.new()
	OS.add_logger(_logger)
	for path: String in paths:
		_audit_path(path)
	OS.remove_logger(_logger)
	_logger = null

	var exit_code: int = _print_results(fail_on_warnings)
	quit(exit_code)


func _print_results(fail_on_warnings: bool) -> int:
	var warn_count: int = _warnings.size()
	var fail_count: int = _failures.size()
	var counts: Array[int] = [_checked_scripts, _checked_scenes, warn_count, fail_count]
	var fmt: String = "[AUDIT] Scripts: %d, Scenes: %d, Warnings: %d, Failures: %d"
	print(fmt % counts)

	for warning: String in _warnings:
		print("[AUDIT] WARN: %s" % warning)

	for failure: String in _failures:
		print("[AUDIT] FAIL: %s" % failure)

	var has_errors: bool = not _failures.is_empty()
	var has_fatal_warnings: bool = fail_on_warnings and not _warnings.is_empty()
	if has_fatal_warnings:
		print("[AUDIT] FAIL: Warnings treated as errors (--fail-on-warnings).")

	return 1 if has_errors or has_fatal_warnings else 0


func _collect_target(target: String, scripts_only: bool, paths: Array[String]) -> void:
	var normalized: String = _normalize_target(target)
	if DirAccess.dir_exists_absolute(normalized):
		_collect_dir(normalized, scripts_only, paths)
		return
	if FileAccess.file_exists(normalized):
		if normalized.ends_with(EXT_SCRIPT):
			paths.append(normalized)
			return
		if normalized.ends_with(EXT_SCENE):
			if not scripts_only:
				paths.append(normalized)
			return
		_failures.append("Unsupported file target: %s" % normalized)
		return
	_failures.append("Target path not found: %s" % normalized)


func _collect_dir(dir_path: String, scripts_only: bool, paths: Array[String]) -> void:
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		_failures.append("Failed to open directory: %s" % dir_path)
		return

	var list_err: Error = dir.list_dir_begin()
	if list_err != OK:
		_failures.append("Failed to list directory (%d): %s" % [list_err, dir_path])
		return

	var child_dirs: Array[String] = []
	var child_files: Array[String] = []
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if dir.current_is_dir():
			if not _is_skipped_dir(entry):
				child_dirs.append(entry)
		elif _should_audit_file(entry, scripts_only):
			child_files.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()

	child_files.sort()
	for file_name: String in child_files:
		paths.append(_join_res_path(dir_path, file_name))

	child_dirs.sort()
	for child_dir: String in child_dirs:
		_collect_dir(_join_res_path(dir_path, child_dir), scripts_only, paths)


func _order_paths(raw_paths: Array[String]) -> Array[String]:
	var script_paths: Array[String] = []
	var scene_paths: Array[String] = []
	for path: String in raw_paths:
		if path.ends_with(EXT_SCRIPT):
			script_paths.append(path)
		elif path.ends_with(EXT_SCENE):
			scene_paths.append(path)

	script_paths.sort()
	scene_paths.sort()

	var ordered: Array[String] = _deduplicate_sorted(script_paths)
	for scene_path: String in _deduplicate_sorted(scene_paths):
		ordered.append(scene_path)
	return ordered


func _audit_path(path: String) -> void:
	_logger.reset()
	var resource: Resource = ResourceLoader.load(path)
	var load_errors: Array[String] = _logger.take_errors()
	var error_files: Array[String] = _logger.take_error_files()
	var load_warnings: Array[String] = _logger.take_warnings()

	for err_file: String in error_files:
		_broken_paths[err_file] = true

	for warn_msg: String in load_warnings:
		_warnings.append("%s: %s" % [path, warn_msg])

	var path_errors: Array[String] = []
	if path.ends_with(EXT_SCRIPT):
		_checked_scripts += 1
		if resource == null:
			path_errors.append("Failed to load script")
		elif not resource is Script:
			path_errors.append("Resource is not a Script")
	elif path.ends_with(EXT_SCENE):
		_checked_scenes += 1
		if resource == null:
			path_errors.append("Failed to load scene")
		elif not resource is PackedScene:
			path_errors.append("Resource is not a PackedScene")

	for err_msg: String in load_errors:
		path_errors.append(err_msg)

	if path_errors.is_empty() and _broken_paths.has(path):
		path_errors.append("Resource failed to compile during an earlier load")

	var broken_dep: String = _find_broken_dependency(path)
	if not broken_dep.is_empty():
		path_errors.append("Depends on broken resource: %s" % broken_dep)

	if not path_errors.is_empty():
		_broken_paths[path] = true
		for err_msg: String in path_errors:
			_failures.append("%s: %s" % [path, err_msg])


func _find_broken_dependency(root_path: String) -> String:
	var queue: Array[String] = [root_path]
	var visited: Dictionary[String, bool] = { root_path: true }
	var index: int = 0

	while index < queue.size():
		var current: String = queue[index]
		index += 1
		var deps: PackedStringArray = ResourceLoader.get_dependencies(current)
		for dep: String in deps:
			var dep_path: String = _extract_res_path(dep)
			if dep_path.is_empty():
				continue
			if _broken_paths.has(dep_path):
				return dep_path
			if visited.has(dep_path):
				continue
			visited[dep_path] = true
			if _can_traverse_dependencies(dep_path) and FileAccess.file_exists(dep_path):
				queue.append(dep_path)

	return ""


func _extract_res_path(dep: String) -> String:
	if dep.begins_with(DEFAULT_TARGET):
		return dep
	var parts: PackedStringArray = dep.split("::")
	for part: String in parts:
		if part.begins_with(DEFAULT_TARGET):
			return part
	if dep.begins_with("uid://"):
		var uid: int = ResourceUID.text_to_id(dep)
		if uid != ResourceUID.INVALID_ID and ResourceUID.has_id(uid):
			var resolved: String = ResourceUID.get_id_path(uid)
			if resolved.begins_with(DEFAULT_TARGET):
				return resolved
	return ""


func _can_traverse_dependencies(path: String) -> bool:
	if path.ends_with(EXT_SCRIPT):
		return true
	if path.ends_with(EXT_SCENE):
		return true
	return path.ends_with(EXT_RESOURCE)


func _deduplicate_sorted(sorted_paths: Array[String]) -> Array[String]:
	var unique_paths: Array[String] = []
	var previous: String = ""
	for path: String in sorted_paths:
		if path != previous:
			unique_paths.append(path)
			previous = path
	return unique_paths


func _normalize_target(target: String) -> String:
	var normalized: String = target
	while normalized.length() > DEFAULT_TARGET.length() and normalized.ends_with("/"):
		normalized = normalized.left(normalized.length() - 1)
	return normalized


func _join_res_path(base_dir: String, entry: String) -> String:
	if base_dir.ends_with("/"):
		return base_dir + entry
	return base_dir + "/" + entry


func _is_skipped_dir(dir_name: String) -> bool:
	return dir_name.begins_with(".") or SKIP_DIRS.has(dir_name)


func _should_audit_file(path: String, scripts_only: bool) -> bool:
	if path.ends_with(EXT_SCRIPT):
		return true
	if scripts_only:
		return false
	return path.ends_with(EXT_SCENE)


class AuditLogger extends Logger:
	var _mutex: Mutex = Mutex.new()
	var _errors: Array[String] = []
	var _error_files: Array[String] = []
	var _warnings: Array[String] = []


	func reset() -> void:
		_mutex.lock()
		_errors.clear()
		_error_files.clear()
		_warnings.clear()
		_mutex.unlock()


	func take_errors() -> Array[String]:
		_mutex.lock()
		var out: Array[String] = []
		for item: String in _errors:
			out.append(item)
		_errors.clear()
		_mutex.unlock()
		return out


	func take_error_files() -> Array[String]:
		_mutex.lock()
		var out: Array[String] = []
		for item: String in _error_files:
			out.append(item)
		_error_files.clear()
		_mutex.unlock()
		return out


	func take_warnings() -> Array[String]:
		_mutex.lock()
		var out: Array[String] = []
		for item: String in _warnings:
			out.append(item)
		_warnings.clear()
		_mutex.unlock()
		return out


	func _log_error(
		_function: String,
		file: String,
		line: int,
		code: String,
		rationale: String,
		_editor_notify: bool,
		error_type: int,
		_script_backtraces: Array[ScriptBacktrace],
	) -> void:
		var detail: String = rationale if not rationale.is_empty() else code
		var entry: String = detail
		if not file.is_empty():
			if line > 0:
				entry = "%s (%s:%d)" % [detail, file, line]
			else:
				entry = "%s (%s)" % [detail, file]

		_mutex.lock()
		if error_type == ERROR_TYPE_WARNING:
			_warnings.append(entry)
		else:
			_errors.append(entry)
			if file.begins_with("res://") and not _error_files.has(file):
				_error_files.append(file)
		_mutex.unlock()
