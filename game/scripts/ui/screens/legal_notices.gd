# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name LegalNotices
extends RefCounted
## The imprint, the privacy notice, the rules for riding together and the health notice, as cards for the About page.
## docs/LEGAL.md holds the same texts in both languages; the menu test keeps them equal.

const IMPRINT := ["LEGAL_IMPRINT_1", "LEGAL_IMPRINT_2", "LEGAL_IMPRINT_3"]
## Heading and text of each part of the privacy notice.
const PRIVACY := [
	["LEGAL_PRIV_WHO", "LEGAL_PRIV_WHO_T"],
	["LEGAL_PRIV_LOCAL", "LEGAL_PRIV_LOCAL_T"],
	["LEGAL_PRIV_ONLINE", "LEGAL_PRIV_ONLINE_T"],
	["LEGAL_PRIV_BASIS", "LEGAL_PRIV_BASIS_T"],
	["LEGAL_PRIV_HOST", "LEGAL_PRIV_HOST_T"],
	["LEGAL_PRIV_MAIL", "LEGAL_PRIV_MAIL_T"],
	["LEGAL_PRIV_OWN", "LEGAL_PRIV_OWN_T"],
	["LEGAL_PRIV_RIGHTS", "LEGAL_PRIV_RIGHTS_T"],
	["LEGAL_PRIV_OBJECT", "LEGAL_PRIV_OBJECT_T"],
]
const RULES := ["LEGAL_RULES_1", "LEGAL_RULES_2", "LEGAL_RULES_3"]
const HEALTH := ["LEGAL_HEALTH_1", "LEGAL_HEALTH_2", "LEGAL_HEALTH_3", "LEGAL_HEALTH_4"]


## Every key of the legal texts, for the test that compares them with docs/LEGAL.md.
static func keys() -> Array[String]:
	var out: Array[String] = ["LEGAL_IMPRINT", "LEGAL_PRIVACY", "LEGAL_RULES", "LEGAL_HEALTH"]
	out.append_array(IMPRINT)
	for part: Array in PRIVACY:
		out.append_array(part)
	out.append_array(RULES)
	out.append_array(HEALTH)
	return out


static func health_paragraphs() -> Array[String]:
	var out: Array[String] = []
	for key: String in HEALTH:
		out.append(TranslationServer.translate(key))
	return out


## The cards, below the credits.
static func add_to(parent: Control) -> void:
	var imprint := Ui.card(parent)
	imprint.add_child(Ui.caption(TranslationServer.translate("LEGAL_IMPRINT")))
	for key: String in IMPRINT:
		imprint.add_child(Ui.wrapped(TranslationServer.translate(key), 16))
	var privacy := Ui.card(parent)
	privacy.add_child(Ui.caption(TranslationServer.translate("LEGAL_PRIVACY")))
	for part: Array in PRIVACY:
		privacy.add_child(Ui.label(TranslationServer.translate(part[0]), 17, Ui.TEXT))
		privacy.add_child(Ui.wrapped(TranslationServer.translate(part[1]), 16))
	var rules := Ui.card(parent)
	rules.add_child(Ui.caption(TranslationServer.translate("LEGAL_RULES")))
	for key: String in RULES:
		rules.add_child(Ui.wrapped(TranslationServer.translate(key), 16))
	var health := Ui.card(parent)
	health.add_child(Ui.caption(TranslationServer.translate("LEGAL_HEALTH")))
	for text: String in health_paragraphs():
		health.add_child(Ui.wrapped(text, 16))
