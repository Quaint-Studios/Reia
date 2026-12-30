extends GdUnitTestSuite


func test_safe_connect_invokes_callback() -> void:
	var emitter: TestEmitter = TestEmitter.new()
	var received: Array[int] = []
	var callback: Callable = func(value: int) -> void:
		received.append(value)

	Signals.safe_connect(emitter.ping, callback, "test_safe_connect_invokes_callback")
	emitter.ping.emit(42)

	@warning_ignore("return_value_discarded")
	assert_int(received.size()).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(received[0]).is_equal(42)


func test_safe_connect_is_idempotent() -> void:
	var emitter: TestEmitter = TestEmitter.new()
	var call_count: Array[int] = [0]
	var callback: Callable = func(_value: int) -> void:
		call_count[0] += 1

	Signals.safe_connect(emitter.ping, callback, "test_safe_connect_is_idempotent")
	Signals.safe_connect(emitter.ping, callback, "test_safe_connect_is_idempotent")
	emitter.ping.emit(7)

	@warning_ignore("return_value_discarded")
	assert_int(call_count[0]).is_equal(1)


func test_safe_connect_respects_flags() -> void:
	var emitter: TestEmitter = TestEmitter.new()
	var received: Array[int] = []
	var callback: Callable = func(value: int) -> void:
		received.append(value)

	Signals.safe_connect(
		emitter.ping,
		callback,
		"test_safe_connect_respects_flags",
		Object.CONNECT_ONE_SHOT,
	)
	emitter.ping.emit(1)
	emitter.ping.emit(2)

	@warning_ignore("return_value_discarded")
	assert_int(received.size()).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(received[0]).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_bool(emitter.ping.is_connected(callback)).is_false()


func test_safe_connect_rejects_empty_context() -> void:
	var emitter: TestEmitter = TestEmitter.new()
	var callback: Callable = func(_value: int) -> void:
		pass
	var action: Callable = func() -> void:
		Signals.safe_connect(emitter.ping, callback, "")

	@warning_ignore("redundant_await", "return_value_discarded")
	await assert_error(action).is_runtime_error(
		"Assertion failed: Signals.safe_connect requires a context string",
	)

	@warning_ignore("return_value_discarded")
	assert_bool(emitter.ping.is_connected(callback)).is_false()


func test_safe_connect_rejects_null_signal() -> void:
	var callback: Callable = func() -> void:
		pass
	var action: Callable = func() -> void:
		Signals.safe_connect(Signal(), callback, "null_sig_ctx")

	@warning_ignore("redundant_await", "return_value_discarded")
	await assert_error(action).is_runtime_error(
		"Assertion failed: Signals.safe_connect requires a non-null signal in null_sig_ctx",
	)


func test_safe_connect_rejects_invalid_callable() -> void:
	var emitter: TestEmitter = TestEmitter.new()
	var action: Callable = func() -> void:
		Signals.safe_connect(emitter.ping, Callable(), "bad_cb_ctx")

	@warning_ignore("redundant_await", "return_value_discarded")
	await assert_error(action).is_runtime_error(
		"Assertion failed: Signals.safe_connect requires a valid callable in bad_cb_ctx",
	)


class TestEmitter extends RefCounted:
	signal ping(value: int)
