# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MenuKeys
extends RefCounted
## Where an arrow key, the D-pad or the stick leads in the menus: left and right to what is
## level with the selected control, up and down through its card and its list before they leave
## them. The engine alone takes the nearest control. It went from the settings' tabs to the
## bar at the top, and passed by the rows of a list that were out of sight.

const SIDES := {&"ui_left": SIDE_LEFT, &"ui_up": SIDE_TOP, &"ui_right": SIDE_RIGHT, &"ui_down": SIDE_BOTTOM}
const TOUCHING := 6.0          # controls may overlap by this much and still lie side by side, units
const ROW := 40.0              # what a held key scrolls at a time, units
const RING := 6.0              # room around the selected control for Ui.focus_ring(), units


## The control that comes next. Null if there is none, or if the list has more to read first.
## The bar is a row of its own: left and right neither enter nor leave it.
static func beside(from: Control, side: Side, root: Control, bar: Control) -> Control:
	var to: Control
	if side == SIDE_LEFT or side == SIDE_RIGHT:
		to = _level_with(from, side, bar if bar.is_ancestor_of(from) else root, bar)
	else:
		to = _in_next_row(from, side, root)
	# Into a row of tabs it goes where the lit one is.
	var group := (to as BaseButton).button_group if to is BaseButton else null
	if group != null and not (from is BaseButton and (from as BaseButton).button_group == group):
		var lit := group.get_pressed_button()
		if lit != null and _can_select(lit):
			return lit
	return to


## Scrolls a page that has no further control in this direction, by a third of what it shows.
## From outside a list that has controls in sight it stays put: they can be selected.
static func read_on(page: Control, from: Control, side: Side, held: bool) -> void:
	var own := list_around(from)
	for n: Node in ([own] if own != null else page.find_children("*", "ScrollContainer", true, false)):
		var list := n as ScrollContainer
		if list.is_visible_in_tree() and left_to_read(list, side) > 0.0 and (own != null or side == SIDE_TOP or not _offers_control(list)):
			list.scroll_vertical += int(ROW if held else list.size.y / 3.0) * (1 if side == SIDE_BOTTOM else -1)
			return


## A list follows the selection just far enough to show the control. Its ring needs a bit more.
static func show_ring(c: Control) -> void:
	var list := list_around(c.get_parent())
	if list != null and list.follow_focus and c.has_focus(true) and c.size.y + 2.0 * RING < list.size.y:
		var top := c.global_position.y - (list.get_child(0) as Control).global_position.y
		list.scroll_vertical = int(clampf(list.scroll_vertical, ceilf(top + c.size.y + RING - list.size.y), top - RING))


## How far a list can still be scrolled up or down.
static func left_to_read(list: ScrollContainer, side: Side) -> float:
	var bar := list.get_v_scroll_bar()
	return bar.max_value - bar.page - bar.value if side == SIDE_BOTTOM else bar.value


static func list_around(c: Node) -> ScrollContainer:
	while c != null and not c is ScrollContainer:
		c = c.get_parent()
	return c as ScrollContainer


## Left and right: the first one level with `from`, otherwise the nearest one.
static func _level_with(from: Control, side: Side, place: Control, bar: Control) -> Control:
	var list := list_around(from)
	var a := _turned(from.get_global_rect() if list == null else _moved_into(from.get_global_rect(), list.get_global_rect()), side)
	var found := _on_side(a, side, place, from)
	var best: Control = null
	var best_level := false
	var least := INF
	for c: Control in found:
		if bar != place and bar.is_ancestor_of(c):
			continue
		var b: Rect2 = found[c]
		var off := absf(b.get_center().x - a.get_center().x)
		var level := off <= maxf(a.size.x, b.size.x) * 0.5
		var far := b.position.y - a.end.y + off * 0.01 if level else Vector2(b.position.y - a.end.y, 2.0 * _aside(a, b)).length()
		if (level and not best_level) or (level == best_level and far < least):
			best = c
			best_level = level
			least = far
	return best


## Up and down: the next row in the card or list around `from`, then in what lies around that.
## Another column is not the next row. It comes last.
static func _in_next_row(from: Control, side: Side, root: Control) -> Control:
	var a := _turned(from.get_global_rect(), side)
	var other_column: Control = null
	var searched: Node = null
	var place: Node = from
	while place != null:
		var rows := {}
		var columns := {}
		var found := _on_side(a, side, place, from)
		for c: Control in found:
			if searched != null and searched.is_ancestor_of(c):
				continue
			var part: Node = c
			while part.get_parent() != place:
				part = part.get_parent()
			if place is VBoxContainer or place is GridContainer or _aside(a, _turned((part as Control).get_global_rect(), side)) == 0.0:
				rows[c] = found[c]
			else:
				columns[c] = found[c]
		if not rows.is_empty():
			return _nearest(rows, a)
		if other_column == null and not columns.is_empty():
			other_column = _nearest(columns, a)
		if place is ScrollContainer:
			if left_to_read(place as ScrollContainer, side) > ROW:
				return null
			# For what is outside, a control that was scrolled out of sight is at the list's edge.
			a = _turned(_moved_into(from.get_global_rect(), (place as ScrollContainer).get_global_rect()), side)
		if place == root:
			break
		searched = place
		place = place.get_parent()
	return other_column


## Of the first row in `found` the one that is the least to the side.
static func _nearest(found: Dictionary, a: Rect2) -> Control:
	var row: Rect2 = found.values().reduce(func(x: Rect2, y: Rect2) -> Rect2: return y if y.position.y < x.position.y else x)
	var best: Control = null
	var least := INF
	for c: Control in found:
		var b: Rect2 = found[c]
		var far := _aside(a, b) + absf(b.get_center().x - a.get_center().x) * 0.01
		if b.position.y <= row.get_center().y and far < least:
			best = c
			least = far
	return best


## What can be selected inside `place` and lies on that side of `a`, each with its rectangle
## as if the side were below.
static func _on_side(a: Rect2, side: Side, place: Node, from: Control) -> Dictionary:
	var found := {}
	for n: Node in place.find_children("*", "Control", true, false):
		if n != from and _can_select(n as Control):
			var r := _in_reach(n as Control, from)
			if r.has_area() and _turned(r, side).position.y - a.end.y > -TOUCHING:
				found[n] = _turned(r, side)
	return found


static func _aside(a: Rect2, b: Rect2) -> float:
	return maxf(0.0, maxf(b.position.x - a.end.x, a.position.x - b.end.x))


static func _can_select(c: Control) -> bool:
	return c.is_visible_in_tree() and c.get_focus_mode_with_override() == Control.FOCUS_ALL and not (c is BaseButton and (c as BaseButton).disabled)


## The part of a control that its list shows, and in the list of `from` also half a page on:
## what lies further away is scrolled to first, so that nobody skips the text before it.
static func _in_reach(c: Control, from: Control) -> Rect2:
	var r := c.get_global_rect()
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			var seen := (p as ScrollContainer).get_global_rect()
			r = r.intersection(seen.grow_individual(seen.size.x * 0.5, seen.size.y * 0.5, seen.size.x * 0.5, seen.size.y * 0.5) if p.is_ancestor_of(from) else seen)
		p = p.get_parent()
	return r


static func _offers_control(list: ScrollContainer) -> bool:
	return list.find_children("*", "Control", true, false).any(func(n: Node) -> bool:
		return _can_select(n) and (n as Control).get_global_rect().intersects(list.get_global_rect()))


static func _moved_into(r: Rect2, area: Rect2) -> Rect2:
	r.position = r.position.clamp(area.position, (area.end - r.size).max(area.position))
	return r


## The rectangle as if `side` were below.
static func _turned(r: Rect2, side: Side) -> Rect2:
	if side == SIDE_LEFT or side == SIDE_RIGHT:
		r = Rect2(r.position.y, r.position.x, r.size.y, r.size.x)
	if side == SIDE_LEFT or side == SIDE_TOP:
		r.position.y = -r.end.y
	return r
