# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name LicensesScreen
extends MenuScreen
## The licence texts and copyright lines of the engine and the libraries Indora
## ships with, from res://legal/ (written by tools/third_party_notices.py). A
## phone has no folder to look in, so the game shows them itself, a page at a time.

const FILE := "res://legal/THIRD_PARTY_LICENSES.md"
const PAGE_CHARS := 40000

var _pages := PackedStringArray()
var _page := 0
var _text: Label
var _status: Label
var _prev: Button
var _next: Button
var _scroll: ScrollContainer


## The file as plain text in pages, cut at the borders of its sections: headings
## lose their markdown marks, code fences and comments are left out.
static func pages(source: String, limit := PAGE_CHARS) -> PackedStringArray:
	var sections: Array[String] = []
	var section := ""
	var fenced := false
	for line in source.replace("\r", "").split("\n"):
		if line.begins_with("```") or line.begins_with("~~~~"):
			fenced = not fenced
			continue
		if not fenced and line.begins_with("<!--"):
			continue
		if not fenced and line.begins_with("#"):
			if section.strip_edges() != "":
				sections.append(section.strip_edges())
			section = line.lstrip("#").strip_edges() + "\n"
		else:
			section += line + "\n"
	if section.strip_edges() != "":
		sections.append(section.strip_edges())
	var out := PackedStringArray()
	var page := ""
	for s in sections:
		if page != "" and page.length() + s.length() > limit:
			out.append(page)
			page = ""
		page += ("\n\n\n" if page != "" else "") + s
	if page != "":
		out.append(page)
	return out


func build() -> void:
	_pages = pages(FileAccess.get_file_as_string(FILE))
	var v := page(tr("LICENSES_TITLE"), 1100)
	v.add_child(Ui.wrapped(tr("LICENSES_INTRO"), 16))
	var bar := Ui.hbox(14)
	_prev = Ui.button(tr("LICENSES_PREV"), 150, 18)
	_prev.pressed.connect(_go.bind(-1))
	_status = Ui.label("", 17, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_next = Ui.button(tr("LICENSES_NEXT"), 150, 18)
	_next.pressed.connect(_go.bind(1))
	for n: Control in [_prev, _status, _next]:
		bar.add_child(n)
	v.add_child(bar)
	var body := scroller(v, 12)
	_scroll = body.get_parent().get_parent() as ScrollContainer
	_text = Ui.wrapped("", 14, Ui.TEXT)
	body.add_child(_text)
	_show(0)


func first_focus() -> Control:
	return _next


func _go(step: int) -> void:
	_show(_page + step)


func _show(i: int) -> void:
	_page = clampi(i, 0, maxi(_pages.size() - 1, 0))
	_text.text = _pages[_page] if not _pages.is_empty() else ""
	_status.text = tr("LICENSES_PAGE") % [_page + 1, maxi(_pages.size(), 1)]
	_prev.disabled = _page == 0
	_next.disabled = _page >= _pages.size() - 1
	if _prev.disabled and _prev.has_focus():
		_next.grab_focus()
	elif _next.disabled and _next.has_focus():
		_prev.grab_focus()
	_scroll.scroll_vertical = 0
