class_name WorkbenchRateLimitChecks
extends RefCounted
## Writes are limited per actor over a sliding window; reads are not counted.


static func run(test: Node) -> void:
	test._section("writes are rate limited per actor")
	var api: GSWorkbenchApi = test._api()
	var t := [0.0]
	api.clock = func() -> float: return t[0]
	api.write_limit = 3
	api.write_window_sec = 10.0
	var a := GSWorkbenchApi.TOKEN_ACTOR
	var ok := 0
	for i in 3:
		ok += 1 if api.handle(a, test._req("set", "npc", "zombie", "health", 100 + i)).ok else 0
	test._check(ok == 3, "writes up to the limit pass")
	test._check(test._code(api.handle(a, test._req("set", "npc", "zombie", "health", 9))) == "rate_limited", "the next write is refused as rate_limited")
	test._check(api.handle(a, test._req("get")).value["values"]["health"] == 102, "a refused write changed nothing, and reads are not counted")
	test._check(api.handle("mod", test._req("set", "npc", "zombie", "health", 5)).ok, "another actor has its own budget")
	t[0] = 10.5
	test._check(api.handle(a, test._req("set", "npc", "zombie", "health", 7)).ok, "the window slides and writes pass again")
