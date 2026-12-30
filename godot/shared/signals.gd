class_name Signals
extends RefCounted


static func safe_connect(sig: Signal, callable: Callable, context: String, flags: int = 0) -> void:
	if context.is_empty():
		var msg: String = "Signals.safe_connect requires a context string"
		push_error(msg)
		assert(false, msg)
		return
	if sig.is_null():
		var msg: String = "Signals.safe_connect requires a non-null signal in %s" % context
		push_error(msg)
		assert(false, msg)
		return
	if not callable.is_valid():
		var msg: String = "Signals.safe_connect requires a valid callable in %s" % context
		push_error(msg)
		assert(false, msg)
		return

	if sig.is_connected(callable):
		return

	var err: Error = sig.connect(callable, flags) as Error
	if err != OK:
		var msg: String = "Signals.safe_connect failed (%s) in %s" % [error_string(err), context]
		push_error(msg)
		assert(false, msg)
