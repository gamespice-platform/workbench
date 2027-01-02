class_name WorkbenchKindFlagChecks
extends RefCounted
## A kind with its own flag is refused without it on get, changes and set.


static func run(test: Node, api: GSWorkbenchApi, a: Variant) -> void:
	api.handle(a, test._req("set", "npc", "zombie", "health", 300))
	api.kind_flags = {"npc": "root"}
	test._check(api.handle("mod", {"op": "changes"}).value["profiles"].is_empty(), "a gated kind's changes are left out without its flag")
	test._check(not api.handle(a, {"op": "changes"}).value["profiles"].is_empty(), "a holder of the flag still sees them")
	test._check(test._code(api.handle("mod", test._req("get"))) == GSError.CODE_FORBIDDEN, "get of a gated kind needs its flag")
	api.permit = func(actor: Variant, flag: String) -> bool: return actor == "editor" and flag != "root"
	test._check(test._code(api.handle("editor", test._req("set", "npc", "zombie", "health", 200))) == GSError.CODE_FORBIDDEN, "set of a gated kind needs its flag")
	test._check(api.handle(a, test._req("get")).value["values"]["health"] == 300, "the refused set changed nothing")
