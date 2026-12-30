extends GdUnitTestSuite


func test_gdunit_runner_executes() -> void:
	var actual: int = 1 + 1
	@warning_ignore("return_value_discarded")
	assert_int(actual).is_equal(2)
	@warning_ignore("return_value_discarded")
	assert_bool(true).is_true()


func test_rust_core_gdextension_registered() -> void:
	var is_registered: bool = ClassDB.class_exists(&"RustCore")
	@warning_ignore("return_value_discarded")
	assert_bool(is_registered).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(ClassDB.can_instantiate(&"RustCore")).is_true()
