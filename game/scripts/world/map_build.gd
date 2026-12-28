# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MapBuild
extends RefCounted
## A map in the making: the land with its roads and routes, and the scenery on it
## (everything of WorldBuilder that the home screen shows). start() makes it on
## another thread in a tree of its own, so menus and the loading screen keep
## moving; run() makes it at once. What only a ride needs stays in `rest`, to be
## run on the main thread once `root` stands in the scene.

var style := ""
var gen: WorldGen
var routes: Array[Route] = []
var builder: WorldBuilder
var root: Node3D
var rest: Array[Dictionary] = []     # WorldBuilder.steps() left to do
## Where it is: the text and 0..1 for a loading screen.
var doing := "LOAD_LAND"
var part := 0.0

const LAND_MS := 2600.0              # rough cost of the land, like `ms` of the steps

var _thread: Thread
var _stop := false
var _began := 0


func _init(map_style: String, erosion := -1) -> void:
	style = WorldStyle.valid(map_style)
	gen = WorldGen.new(7, style)
	if erosion >= 0:
		gen.erosion_droplets = erosion


func start() -> void:
	if _thread == null:
		_began = Time.get_ticks_msec()
		_thread = Thread.new()
		_thread.start(run, Thread.PRIORITY_LOW)


func run() -> void:
	make_land()
	make_scenery()


func make_land() -> void:
	gen.generate()
	routes = Route.all(gen)


func make_scenery() -> void:
	builder = WorldBuilder.new(gen)
	builder.style = style
	root = Node3D.new()
	root.name = "World"
	var todo: Array[Dictionary] = []
	for s: Dictionary in builder.steps(root):
		(todo if s.get("scenery", true) else rest).append(s)
	var total := LAND_MS
	for s: Dictionary in todo:
		total += float(s.ms)
	part = LAND_MS / total
	for s: Dictionary in todo:
		if _stop:
			break
		doing = s.text
		(s.run as Callable).call()
		part += float(s.ms) / total
	builder.wait_for_scatter()      # given up halfway, it may still be at work


## Call it every frame. The thread asks the renderer for something hundreds of
## times (the shape of a mesh, a picture), which is answered on the main thread
## and else only once per frame: this answers for up to `ms` milliseconds.
func help(ms: float) -> void:
	var until := Time.get_ticks_usec() + int(ms * 1000.0)
	while _thread and _thread.is_alive() and part > 0.0 and Time.get_ticks_usec() < until:
		RenderingServer.force_sync()


## True when the land and the scenery are there (the thread is gone then).
func is_done() -> bool:
	if _thread and not _thread.is_alive():
		_thread.wait_to_finish()
		_thread = null
		print("Map %s made in the background in %d ms" % [style, Time.get_ticks_msec() - _began])
	return _thread == null and root != null


## How far it is; the land itself reports nothing, so time stands in for it.
func progress() -> float:
	return part if part > 0.0 else minf((Time.get_ticks_msec() - _began) / (LAND_MS * 4.0), 0.3)


## Not needed any more: the thread ends after the piece it is working on.
func cancel() -> void:
	_stop = true


## Throws away what was made. With `wait` even when the thread is still working
## (the end of the program): it may be waiting for the renderer meanwhile.
func dispose(wait := false) -> bool:
	_stop = true
	while wait and _thread and _thread.is_alive():
		RenderingServer.force_sync()
		OS.delay_msec(2)
	if _thread and _thread.is_alive():
		return false
	if _thread:
		_thread.wait_to_finish()
		_thread = null
	if root and not root.is_inside_tree():
		root.free()
	root = null
	return true
