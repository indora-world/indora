# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name CoachLines
extends RefCounted
## Written lines and offline post-ride reviews for all four coach/commentator
## characters, authored separately in English and German so both sound natural
## and funny. Works without any AI connection.
##
## Characters:
##   off         - quiet (default)
##   friendly    - warm, easygoing riding companion
##   encouraging - focused, motivating performance coach
##   insulting   - deadpan sarcastic coach (teases the ride, never the person)
##   commentator - dramatic broadcast commentator treating every ride as a final

const OFF := "off"
const FRIENDLY := "friendly"
const ENCOURAGING := "encouraging"
const INSULTING := "insulting"
const COMMENTATOR := "commentator"

const CHARACTERS: Array[String] = [OFF, FRIENDLY, ENCOURAGING, INSULTING, COMMENTATOR]
const ACTIVE_CHARACTERS: Array[String] = [FRIENDLY, ENCOURAGING, INSULTING, COMMENTATOR]
const MOMENTS: Array[String] = [
	"start", "climb", "interval", "record", "overtaking",
	"drinking", "secret", "easing_off", "steady",
]

const META := {
	OFF: {name_key = "COACH_CHAR_OFF", desc_key = "COACH_DESC_OFF", badge_key = "COACH_BADGE_OFF", icon = "user", color = Color(0.9, 0.92, 0.97, 0.62)},
	FRIENDLY: {name_key = "COACH_CHAR_FRIENDLY", desc_key = "COACH_DESC_FRIENDLY", badge_key = "COACH_BADGE_FRIENDLY", icon = "sun", color = Color(0.47, 0.86, 0.75)},
	ENCOURAGING: {name_key = "COACH_CHAR_ENCOURAGING", desc_key = "COACH_DESC_ENCOURAGING", badge_key = "COACH_BADGE_ENCOURAGING", icon = "bolt", color = Color(1.0, 0.71, 0.33)},
	INSULTING: {name_key = "COACH_CHAR_INSULTING", desc_key = "COACH_DESC_INSULTING", badge_key = "COACH_BADGE_INSULTING", icon = "steep", color = Color(1.0, 0.56, 0.45)},
	COMMENTATOR: {name_key = "COACH_CHAR_COMMENTATOR", desc_key = "COACH_DESC_COMMENTATOR", badge_key = "COACH_BADGE_COMMENTATOR", icon = "trophy", color = Color(1.0, 0.84, 0.32)},
}

const WEEKDAYS_EN := ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
const WEEKDAYS_DE := ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]

## Separately authored English and German lines.
## Placeholders: {day}, {route}, {watts}, {target}, {grade}, {record}, {rides}, {secret}
const BANK := {
	COMMENTATOR: {
		"en": {
			"start": [
				"And we are underway on this electric {day}! Millions of imaginary viewers are glued to their sofas for {route}.",
				"The neutral flag drops on {route}! Ride number {rides} begins, and the atmosphere is already deafening.",
				"Ladies and gentlemen, welcome to the grand final of {day} evening indoor cycling on {route}!",
				"One rider, one trainer, zero excuses — the world championship of living-room watts has officially begun!",
				"The pedals turn, the flywheel sings, and {route} braces itself for an absolute classic.",
				"Start number one rolls off the ramp! After {rides} rides in the legs, you can feel the tension in the booth.",
				"Forget quiet training rides — the helicopters are overhead and {route} is open for drama!",
				"On a {day} like this, legends are forged right here on {route}. Fasten your seatbelts!",
			],
			"climb": [
				"The road tilts skyward at {grade}%! This is where contenders are separated from tourists!",
				"We hit the slopes at {grade}% — {watts} W on the pedals and the crowd along the barriers is losing its mind!",
				"A savage {grade}% ramp rises ahead! The summit banner is calling, and gravity just filed a protest.",
				"Up onto the climb! {watts} W into a {grade}% wall — pure, unfiltered mountain theatre!",
				"The gradient bites at {grade}%! The commissaire's car can barely keep up with this cadence!",
				"Into the high country now! Every single watt of those {watts} W is echoing off the cliffs!",
				"Oh, look at the road rearing up at {grade}%! You can practically hear the cowbells from here!",
				"Here comes the decisive climb! At {grade}%, tactics go out the window and pure grit takes the wheel.",
			],
			"interval": [
				"The attack launches! Target {target} W — the peloton behind is splintering into tiny pieces!",
				"A blistering surge in the script! {watts} W against a {target} W target — textbook time-trial fury!",
				"Here comes the next effort block! The director in the team car is leaning out the window shouting encouragement!",
				"Full gas on the schedule! Holding {watts} W when the clock demands {target} W — clinical precision!",
				"The breakaway clock is ticking and the legs are answering every single call!",
				"A sudden change of rhythm! Nobody in the virtual bunch saw this interval coming!",
				"Right on the target line at {target} W — that is metronomic, championship-grade pacing!",
			],
			"record": [
				"STOP THE CLOCKS! A brand-new personal record — {watts} W! Rewrite the history books immediately!",
				"HISTORY IN THE MAKING! That {record} just shattered into a thousand glittering pieces!",
				"Unbelievable scenes! {watts} W and a new {record} — the commentary box has completely lost its headset!",
				"They will talk about this {day} for decades! A fresh {record} stamped straight onto the leaderboard!",
				"Out of nowhere, a thunderbolt! New {record} at {watts} W — absolute goosebumps!",
				"The record book is on fire! {watts} W and a shiny new {record} to hang in the hall of fame!",
				"Stand up and applaud! That {record} is the performance of the season, bar none!",
				"Incredible! Every previous ride just got demoted by that monstrous {record}!",
			],
			"overtaking": [
				"Swinging out into the wind and sweeping past! That overtake was smoother than fresh tarmac!",
				"Wait — a decisive move on the outside! Another rival left staring at the rear wheel!",
				"Blink and you missed it! Clean overtake, zero hesitation, maximum style points!",
				"Coming through on the left like an express train! The bunch had no answer to that!",
				"Ruthless positioning! Passing on {route} with the composure of a ten-time champion!",
				"And there goes the pass! You could almost hear the rival mutter 'how many watts was that?!'",
				"A bold surge past the traffic — the fans at the roadside are waving their caps!",
				"Cleared them with room to spare! That is how you command the asphalt on a {day}!",
			],
			"drinking": [
				"Crucial tactical moment: reaching for the bidon! Hydration wins grand tours, folks!",
				"One hand off the bars for a silky-smooth bottle grab — the team director nods in solemn approval!",
				"Feed-zone mastery! Taking a sip mid-stage without dropping a single ounce of dignity!",
				"Look at that bottle technique! Ten out of ten from the judges in the press gallery!",
				"Hydration break at full composure — even champions need water between heroics!",
				"The bidon goes up, the crowd holds its breath, and it slides cleanly back into the cage! Flawless!",
				"Smart veteran move: drinking before the legs ask for it. That is championship race craft!",
			],
			"secret": [
				"Wait — zoom in with the helicopter camera! Did you just spot {secret} beside the road?!",
				"Breaking news from the motorbike crew: {secret} has been discovered on {route}!",
				"Forget the time gaps for a second — {secret} just stole the entire broadcast!",
				"You cannot script this! Eyes sharp enough to uncover {secret} in the middle of a stage!",
				"Hold everything! Our spotters confirm it — {secret} is right there, caught live on camera!",
				"Only a true explorer of {route} finds {secret} while still keeping the cranks turning!",
			],
			"easing_off": [
				"A tactical breather! Sitting up in the saddle to let the legs reset — clever race management.",
				"Easing off the gas for a moment. Even the greatest stages have a quiet valley before the finale.",
				"The tempo softens — smart move to spin it out and save a match for later.",
				"Catching a breath on {route}. No rush, no panic — the road isn't going anywhere.",
				"Dialing it back a notch. Sometimes the bravest move in the race is listening to the legs.",
				"A calm recovery spin after the storm. The crowd respects a rider who paces wisely.",
				"Taking a well-earned pause in the fireworks. Breathe easy and enjoy the view!",
			],
			"steady": [
				"Look at that rhythm on {route} — {watts} W, steady as clockwork on a quiet {day}.",
				"Ride number {rides} rolls on in grand style! Not a single wasted pedal stroke out there.",
				"The camera lingers on a rider completely in the zone at {watts} W — pure poetry in motion.",
				"Another kilometer ticked off on {route}. The commentators are running out of superlatives!",
				"Quietly, relentlessly eating up the tarmac at {watts} W. That is how big rides are built.",
				"If there were a jersey for showing up on a {day} and getting it done, it would already be yours!",
				"Sunlight on the road, {watts} W on the dial, and total command of the stage on {route}.",
			],
		},
		"de": {
			"start": [
				"Und da fällt die Startflagge an diesem historischen {day}! Millionen imaginäre Fans kleben für {route} am Bildschirm!",
				"Ausfahrt Nummer {rides} ist eröffnet! Auf {route} liegt schon jetzt knisternde WM-Atmosphäre in der Luft!",
				"Meine Damen und Herren, willkommen zum großen Abendfinale auf {route} — das Wohnzimmer kocht!",
				"Die Kurbel dreht sich, das Schwungrad singt — auf {route} beginnt gerade ein echter Klassiker!",
				"Startnummer eins rollt von der Rampe! Mit {rides} Fahrten in den Beinen riecht das heute nach ganz großem Sport!",
				"Vergessen Sie ruhiges Grundlagentraining — die Hubschrauber kreisen schon über {route}!",
				"An einem {day} wie diesem werden Legenden geboren. Anschnallen, es geht auf {route}!",
				"Der neutrale Start ist vorbei, das Feld — also genau Sie — setzt sich majestätisch in Bewegung!",
			],
			"climb": [
				"Die Straße bäumt sich auf — {grade}% Steigung! Jetzt zeigt sich, wer hier heute Geschichte schreibt!",
				"Rein in den Anstieg bei {grade}%! {watts} W auf dem Pedal, und am Straßenrand fliegen die Mützen in die Luft!",
				"Eine giftige {grade}%-Rampe voraus! Die Schwerkraft hat offiziell Protest eingelegt — vergeblich!",
				"Es geht bergauf! {watts} W gegen {grade}% — das ist pures, ungefiltertes Bergtheater!",
				"Die Steigung beißt mit {grade}% zu! Selbst das Begleitfahrzeug muss jetzt einen Gang runterschalten!",
				"Hinauf in die Höhe! Jedes einzelne Watt dieser {watts} W hallt dramatisch von den Felsen wider!",
				"Schauen Sie sich diese Rampe an: {grade}%! Man hört förmlich schon die Kuhglocken klingeln!",
				"Hier kommt der Scharfrichter des Tages! Bei {grade}% zählen keine Ausreden, sondern nur noch Tritt für Tritt!",
			],
			"interval": [
				"ATTACKE! Zielwert {target} W — das imaginäre Hauptfeld zerfällt gerade in seine Einzelteile!",
				"Was für eine Tempoverschärfung nach Plan! {watts} W bei {target} W Vorgabe — wie aus dem Lehrbuch!",
				"Nächster Intervallblock! Der Sportliche Leiter lehnt sich aus dem Begleitwagen und nickt anerkennend!",
				"Feuer frei im Trainingsplan! {watts} W sauber am Ziel von {target} W — präzise wie ein Uhrwerk!",
				"Die Uhr tickt, der Block läuft, und die Beine antworten mit chirurgischer Genauigkeit!",
				"Plötzlicher Rhythmuswechsel! Damit hat in der virtuellen Verfolgergruppe niemand gerechnet!",
				"Punktlandung auf {target} W — das ist Zeitfahr-Disziplin auf allerhöchstem Niveau!",
			],
			"record": [
				"HALTEN SIE DIE UHREN AN! Ein brandneuer persönlicher Rekord — {watts} W! Sofort die Geschichtsbücher umschreiben!",
				"WAS FÜR SZENEN! Der bisherige {record} ist gerade in tausend Stücke zerbrochen!",
				"Unglaublich! {watts} W und ein neuer {record} — in der Kommentatorenkabine fliegen die Kopfhörer!",
				"Über diesen {day} wird man noch in Jahren sprechen! Ein frischer {record} für die Ewigkeit!",
				"Wie aus dem Nichts schlägt der Blitz ein! Neuer {record} mit {watts} W — Gänsehaut pur!",
				"Die Bestenliste steht in Flammen! {watts} W und ein glänzender neuer {record}!",
				"Stehende Ovationen! Dieser {record} ist ohne Zweifel das Ausrufezeichen der Saison!",
				"Sensationell! Alle früheren Fahrten müssen heute vor diesem {record} den Hut ziehen!",
			],
			"overtaking": [
				"Raus in den Wind und elegant vorbeigezogen! Ein Überholmanöver wie aus dem Bilderbuch!",
				"Achtung, Attacke auf der Außenbahn! Da bleibt der Konkurrenz nur der Blick aufs Hinterrad!",
				"Einmal blinzeln und schon vorbei! Sauber überholt, null Zögern, volle Stilnote!",
				"Links vorbei wie ein Schnellzug! Auf diesen Antritt hatte heute niemand eine Antwort!",
				"Abgeklärt und souverän auf {route} vorbeigezogen — ganz die Schule eines Seriensiegers!",
				"Und da ist das Manöver perfekt! Man hörte die anderen fast flüstern: ‚Wie viel Watt waren das bitte?!‘",
				"Starkes Überholmanöver im Verkehr — die Zuschauer am Streckenrand sind völlig aus dem Häuschen!",
				"Mit reichlich Platz vorbeigezogen! So regiert man an einem {day} den Asphalt!",
			],
			"drinking": [
				"Entscheidender taktischer Moment: der Griff zur Trinkflasche! Rennen werden bei der Verpflegung gewonnen!",
				"Einhändig zur Flasche, souverän getrunken — der Teamchef klatscht begeistert Beifall!",
				"Perfekte Verpflegung mitten in der Etappe, ohne auch nur einen Hauch Eleganz zu verlieren!",
				"Was für eine Flaschentechnik! Glatte Zehn Komma Null von der Jury in der Pressetribüne!",
				"Trinkpause mit Weltklasse-Ruhe — selbst Legenden brauchen zwischen den Heldentaten Wasser!",
				"Die Flasche geht hoch, das Stadion hält den Atem an, und sie sitzt wieder punktgenau im Halter!",
				"Erfahrenes Renngefühl: trinken, bevor die Beine danach fragen. Chapeau!",
			],
			"secret": [
				"Moment — Helikopterkamera, bitte heranzoomen! War das gerade {secret} am Wegesrand?!",
				"Eilmeldung vom Kameramotorrad: {secret} wurde soeben auf {route} entdeckt!",
				"Vergessen Sie für einen Moment die Abstände — {secret} stiehlt der gesamten Übertragung die Show!",
				"Das kann man nicht erfinden! Wachsame Augen entdecken {secret} mitten im Renntempo!",
				"Alles stehen lassen! Unsere Streckenposten bestätigen es live: {secret}!",
				"Nur echte Kenner von {route} erspähen {secret}, während die Kurbel munter weiterläuft!",
			],
			"easing_off": [
				"Taktische Verschnaufpause! Kurz aufrichten und die Beine lockern — clevere Renneinteilung.",
				"Das Tempo geht etwas raus. Selbst die größten Etappen brauchen ruhige Kilometer zum Durchatmen.",
				"Kurz Luft holen auf {route}. Kein Stress, keine Eile — die Straße läuft nicht weg.",
				"Ein Gang zurück und ganz entspannt rollen lassen. Manchmal ist Klugheit stärker als Vollgas.",
				"Nach dem Feuerwerk eine verdiente Pause für die Beine. Das Publikum applaudiert für gutes Pacing.",
				"Tempo rausgenommen — genau richtig, wenn man auf die Signale der Beine hört.",
				"Ruhige Phase im Rennen. Tief durchatmen, locker treten und kurz die Landschaft genießen!",
			],
			"steady": [
				"Schauen Sie sich diesen Rhythmus auf {route} an — {watts} W, gleichmäßig wie ein Metronom an einem {day}.",
				"Fahrt Nummer {rides} rollt in bester Manier dahin! Kein einziger verschwendeter Tritt!",
				"Die Kamera bleibt auf dieser ruhigen Fahrt bei {watts} W — reine Poesie in Bewegung.",
				"Kilometer um Kilometer auf {route}. Den Kommentatoren gehen langsam die Superlative aus!",
				"Leise, stetig und eindrucksvoll frisst sich dieses Tempo bei {watts} W durch die Strecke.",
				"Gäbe es ein Trikot fürs einfache Losfahren an einem {day}, es wäre längst vergeben!",
				"Schönes Licht auf {route}, {watts} W auf der Anzeige und die Etappe voll im Griff.",
			],
		},
	},
	FRIENDLY: {
		"en": {
			"start": [
				"Great to have you on the bike today! Enjoy {route} at your own pace.",
				"Happy {day}! Let's ease into {route} and let the legs warm up nicely.",
				"Welcome back for ride #{rides}! Settle in and enjoy the scenery on {route}.",
				"Nice one for hopping on today — no rush, just a good spin on {route}.",
			],
			"climb": [
				"Bit of a hill here at {grade}% — find a comfy gear and spin it smoothly.",
				"Up we go on this {grade}% slope! Take it steady, the view at the top is worth it.",
				"Nice little climb coming up at {grade}%. Keep the shoulders loose and breathe easy.",
				"{watts} W up a {grade}% rise — you're handling this hill like a pro.",
			],
			"interval": [
				"New workout block coming up — aim around {target} W and stay relaxed.",
				"Here's the next step at {target} W. Smooth pedal strokes make it fly by.",
				"Nice rhythm on this interval! Keep it comfortable and steady.",
				"Moving into the next segment — settle into {target} W at your own feel.",
			],
			"record": [
				"Whoa, nice! A brand-new {record} at {watts} W — you should be proud of that!",
				"Hey, look at that — new {record}! All those rides are really paying off.",
				"Awesome work! {watts} W and a fresh {record} in the bag!",
				"That was a cracker — a new {record} right there on {route}!",
			],
			"overtaking": [
				"Nice clean pass! Always feels good cruising past on {route}.",
				"Smooth overtake! Plenty of room and a friendly wave as you go by.",
				"Gliding right past them — the legs are clearly feeling good today!",
				"Right on past! Looking super smooth out there.",
			],
			"drinking": [
				"Good call grabbing a sip — staying hydrated makes everything feel better.",
				"Cheers! Nice reminder to keep topped up on water.",
				"Smart move taking a drink before you even feel thirsty.",
				"Hydration check passed with flying colors!",
			],
			"secret": [
				"Ooh, good eye! You spotted {secret}!",
				"Haha, look over there — {secret}! Always fun finding the hidden details.",
				"Nice find! {secret} is one of the best little surprises on {route}.",
				"You found {secret}! That's a fun souvenir for today's ride.",
			],
			"easing_off": [
				"Nice and easy — nothing wrong with taking a breather whenever you feel like it.",
				"Good call easing off for a bit. Spin light and enjoy the coast.",
				"Taking a relaxed moment is part of a good ride. Take all the time you need.",
				"Easy does it — let the legs catch up and enjoy the scenery.",
			],
			"steady": [
				"Lovely steady spin on {route} at {watts} W — feels great out here, doesn't it?",
				"Cruising along nicely on a {day}! Good company and good rhythm.",
				"Holding a really pleasant {watts} W — just soak in the ride.",
				"Everything looks relaxed and smooth at {watts} W. Keep enjoying it!",
			],
		},
		"de": {
			"start": [
				"Schön, dass du heute dabei bist! Genieße {route} ganz in deinem Tempo.",
				"Schönen {day}! Rollen wir uns auf {route} erst mal ganz entspannt ein.",
				"Willkommen zurück zu Fahrt Nummer {rides}! Mach es dir auf {route} gemütlich.",
				"Klasse, dass du dich aufs Rad geschwungen hast — einfach locker losrollen!",
			],
			"climb": [
				"Ein kleiner Anstieg mit {grade}% — such dir einen angenehmen Gang und bleib locker.",
				"Auf geht's die {grade}% hoch! Ganz in Ruhe, oben wartet eine tolle Aussicht.",
				"Schöne Steigung mit {grade}%. Schultern locker lassen und entspannt weiteratmen.",
				"{watts} W bei {grade}% — das sieht richtig rund und souverän aus!",
			],
			"interval": [
				"Nächster Trainingsblock steht an — grob Richtung {target} W und schön locker bleiben.",
				"Weiter geht's mit {target} W. Mit rundem Tritt vergeht der Abschnitt wie im Flug.",
				"Schöner Rhythmus in diesem Block! Bleib ganz entspannt dabei.",
				"Neuer Abschnitt — pendle dich ganz nach Gefühl bei {target} W ein.",
			],
			"record": [
				"Wow, stark! Ein neuer {record} mit {watts} W — darauf kannst du echt stolz sein!",
				"Schau mal an — ein neuer {record}! Die ganze Übung zahlt sich richtig aus.",
				"Richtig klasse! {watts} W und ein frischer {record} im Gepäck!",
				"Was für ein starker Moment — direkt ein neuer {record} auf {route}!",
			],
			"overtaking": [
				"Schön sauber überholt! Fühlt sich immer gut an, so locker vorbeizurollen.",
				"Geschmeidig vorbei! Viel Platz gelassen und freundlich gegrüßt.",
				"Ganz entspannt vorbeigezogen — die Beine fühlen sich heute offensichtlich gut an!",
				"Vorbei und weiter! Sieht super flüssig aus.",
			],
			"drinking": [
				"Gute Idee mit dem Schluck Wasser — ausreichend trinken tut immer gut.",
				"Prost! Super, dass du ans Trinken denkst.",
				"Clever, schon zu trinken, bevor der Durst überhaupt kommt.",
				"Trink-Check mit Bravour bestanden!",
			],
			"secret": [
				"Oh, gutes Auge! Du hast {secret} entdeckt!",
				"Haha, schau mal da drüben — {secret}! Immer lustig, die kleinen Details zu finden.",
				"Toller Fund! {secret} gehört zu den schönsten Überraschungen auf {route}.",
				"Du hast {secret} gefunden! Ein schönes Andenken für die heutige Tour.",
			],
			"easing_off": [
				"Ganz entspannt — eine kleine Verschnaufpause tut zwischendurch richtig gut.",
				"Gute Entscheidung, kurz rauszunehmen. Locker rollen und durchatmen.",
				"Ein ruhiger Moment gehört zu jeder guten Ausfahrt. Lass dir alle Zeit.",
				"Immer mit der Ruhe — Beine ausschütteln und kurz die Landschaft genießen.",
			],
			"steady": [
				"Richtig angenehmer Tritt auf {route} mit {watts} W — fühlt sich gut an, oder?",
				"Schön entspannt unterwegs an diesem {day}! Guter Rhythmus, gute Laune.",
				"Schöne gleichmäßige {watts} W — einfach die Fahrt genießen.",
				"Alles läuft rund und gelassen bei {watts} W. Weiter so!",
			],
		},
	},
	ENCOURAGING: {
		"en": {
			"start": [
				"Let's make this {day} count! Focus on smooth pedalling from the first meter of {route}.",
				"Ride #{rides} is on! Strong posture, steady breathing, and own {route} today.",
				"Great session ahead on {route}. Build into your rhythm and trust your legs.",
				"You showed up — that's already the hardest part. Let's have a sharp ride on {route}!",
			],
			"climb": [
				"{grade}% gradient ahead — keep your cadence high and drive steadily through the pedals!",
				"Time to climb! Holding {watts} W on {grade}% — stay tall, breathe deep, keep it rhythmic.",
				"Attack this {grade}% slope with patience. Smooth torque wins every hill!",
				"Solid work on {grade}% at {watts} W! Every meter up is making you stronger.",
			],
			"interval": [
				"Lock onto {target} W! Stay focused, relax your grip, and nail this block.",
				"New interval: {target} W target. You've got the engine for this — hold it steady!",
				"Right on cue at {watts} W! Controlled breathing, crisp cadence, right to the line.",
				"Stay dialled in on this step — this is where real fitness happens!",
			],
			"record": [
				"Boom! New {record} at {watts} W! That is hard work paying off right in front of you!",
				"New {record} locked in! You just raised your own ceiling — outstanding effort!",
				"{watts} W and a brand-new {record}! Keep believing in what these legs can do!",
				"Crushed it! A fresh {record} on {route} — take a second to appreciate that!",
			],
			"overtaking": [
				"Strong pass! Hold your line and carry that momentum forward.",
				"Great speed differential — clean move right past them on {route}!",
				"Cruising past with authority! Your pacing is really paying off.",
				"Clean overtake! Stay aero, stay smooth, keep rolling.",
			],
			"drinking": [
				"Smart fueling! Consistent sips keep your power sharp all the way to the finish.",
				"Great habit — stay ahead of hydration so your late-ride watts stay high.",
				"Nice bottle grab. Fueling well is half the performance game.",
				"Good timing on the drink — keep the tank topped up!",
			],
			"secret": [
				"Sharp focus even at speed — you spotted {secret}!",
				"Bonus discovery: {secret}! Great awareness out on {route}.",
				"Nice catch spotting {secret} while keeping the rhythm alive!",
				"You found {secret}! Reward yourself with a smile and keep rolling.",
			],
			"easing_off": [
				"Good awareness easing back. Smart recovery is what lets you come back stronger.",
				"Spin easy and reset — listening to your body is a sign of a smart athlete.",
				"Take the breather you need. Quality beats stubbornness every single time.",
				"Easy spin, deep breaths. Recover well and ride at whatever pace feels right.",
			],
			"steady": [
				"Rock-solid {watts} W on {route}! That kind of consistency builds serious fitness.",
				"Dialled in on a {day}! Smooth cadence, steady {watts} W — textbook endurance work.",
				"You're putting real money in the training bank right now at {watts} W.",
				"Stay smooth and patient on {route} — you're riding with real control today.",
			],
		},
		"de": {
			"start": [
				"Machen wir diesen {day} stark! Von den ersten Metern auf {route} sauber in den Tritt finden.",
				"Fahrt Nummer {rides} läuft! Ruhige Atmung, runder Tritt — hol dir heute {route}!",
				"Gute Einheit voraus auf {route}. Sauber einrollen und deinen Beinen vertrauen.",
				"Du bist gestartet — der schwerste Schritt ist geschafft. Jetzt eine starke Runde auf {route}!",
			],
			"climb": [
				"{grade}% Steigung voraus — Trittfrequenz oben halten und gleichmäßig durchziehen!",
				"Zeit zum Klettern! {watts} W bei {grade}% — tief atmen, ruhig bleiben, Meter für Meter!",
				"Geh die {grade}% mit Geduld an. Gleichmäßiger Druck gewinnt jeden Berg!",
				"Starke Arbeit bei {grade}% und {watts} W! Jeder Höhenmeter macht dich stärker.",
			],
			"interval": [
				"Fokus auf {target} W! Hände locker am Lenker und diesen Block sauber nach Hause fahren.",
				"Nächstes Intervall: Ziel {target} W. Du hast die Kraft dafür — ruhig halten!",
				"Genau im Takt bei {watts} W! Ruhige Atmung, sauberer Tritt bis zur Linie.",
				"Bleib konzentriert in diesem Abschnitt — genau hier entsteht echte Form!",
			],
			"record": [
				"Stark! Neuer {record} mit {watts} W! Genau dafür hast du trainiert!",
				"Neuer {record} im Kasten! Du hast deine eigene Messlatte gerade höher gelegt!",
				"{watts} W und ein brandneuer {record}! Großartige Leistung!",
				"Voll abgeliefert! Ein frischer {record} auf {route} — stark gemacht!",
			],
			"overtaking": [
				"Starkes Manöver! Linie halten und den Schwung schön mitnehmen.",
				"Guter Überschuss — sauber vorbeigezogen auf {route}!",
				"Mit klarer Kontrolle vorbei! Dein Pacing zahlt sich voll aus.",
				"Sauber überholt! Kompakt bleiben und flüssig weiterrollen.",
			],
			"drinking": [
				"Clevere Versorgung! Regelmäßige Schlucke halten deine Leistung bis zum Schluss stabil.",
				"Gute Gewohnheit — wer früh trinkt, hat hinten raus mehr Reserven.",
				"Sauber zur Flasche gegriffen. Gute Versorgung gehört zur starken Fahrt dazu.",
				"Gutes Timing fürs Wasser — Speicher schön voll halten!",
			],
			"secret": [
				"Scharfer Blick trotz Tempo — du hast {secret} entdeckt!",
				"Bonus-Fund: {secret}! Starke Übersicht auf {route}.",
				"Gut aufgepasst und {secret} mitgenommen, ohne den Rhythmus zu verlieren!",
				"Du hast {secret} gefunden! Kurz lächeln und weiter im Fluss bleiben.",
			],
			"easing_off": [
				"Gutes Gespür, kurz rauszunehmen. Kluge Erholung macht langfristig stärker.",
				"Locker ausrollen und neu sortieren — auf die Beine zu hören ist echte Stärke.",
				"Nimm dir die Pause, die du brauchst. Qualität schlägt Sturheit immer.",
				"Ruhig weiterkurbeln, tief durchatmen — fahr genau in dem Tempo, das passt.",
			],
			"steady": [
				"Felsenfeste {watts} W auf {route}! Genau diese Konstanz bringt echte Fitness.",
				"Voll im Fokus an diesem {day}! Ruhiger Tritt, stabile {watts} W — Lehrbuch-Ausdauer.",
				"Mit diesen {watts} W zahlst du gerade ordentlich aufs Trainingskonto ein.",
				"Ruhig und kontrolliert auf {route} — heute fährst du richtig stark.",
			],
		},
	},
	INSULTING: {
		"en": {
			"start": [
				"Oh look, the bike remembered you exist on a {day}. Let's see how long {route} lasts.",
				"Ride #{rides}! Still haven't figured out that {route} is easier with a motor, huh?",
				"Finally clipping in on {route}. The flywheel was starting to gather dust.",
				"Big plans for a {day} on {route}? Let's see if the pedals agree.",
			],
			"climb": [
				"{grade}% uphill and suddenly the cassette looks way too small, doesn't it?",
				"Holding {watts} W on a {grade}% slope — bold strategy, letting gravity negotiate.",
				"Oh no, a {grade}% incline! Quick, blame the trainer calibration!",
				"Climbing at {watts} W into {grade}%. The hill is completely unimpressed, by the way.",
			],
			"interval": [
				"Target is {target} W. Feel free to actually visit that neighborhood any time now.",
				"Next interval at {target} W — try not to negotiate with the workout graph.",
				"Another block starts! Even the ERG mode looks sceptical at {watts} W.",
				"{target} W on the screen. Staring at the numbers doesn't make them go up.",
			],
			"record": [
				"Wait — a new {record} at {watts} W?! Check if the power meter is glitching!",
				"Okay, fine, a new {record}. Even a broken clock hits {watts} W eventually.",
				"Hold on, you actually set a {record}? Don't let it go to your head.",
				"A new {record} on {route}! I'll admit it, that was annoyingly decent.",
			],
			"overtaking": [
				"Congrats, you passed someone on a leisurely coffee cruise. Want a parade?",
				"Look at you overtaking on {route} — clearly you timed it while they were coasting.",
				"Wow, a pass! Try not to celebrate so hard you miss the next corner.",
				"Overtaking at last! Only took half of {route} to work up the nerve.",
			],
			"drinking": [
				"Ah yes, the tactical water break — classic excuse to stop looking at the watts.",
				"Drinking already? The bottle is getting more exercise than the chain.",
				"Hydrating like you're crossing a desert instead of riding indoors.",
				"Nice sip! At least your arm cadence is world-class.",
			],
			"secret": [
				"Sightseeing for {secret} now? Good to know you've got spare attention to burn.",
				"You found {secret}! Almost makes up for riding like a tourist on {route}.",
				"Distracted by {secret} — honestly, I respect the commitment to side quests.",
				"Spotted {secret}! Next time maybe spot a bigger gear too.",
			],
			"easing_off": [
				"Taking a breather? Fair enough — even the trainer needed a nap.",
				"Easing off the pedals, I see. Don't worry, the couch isn't going anywhere either.",
				"Ah, switching to scenic-cruise mode. Honestly, smart move — no prizes for suffering.",
				"Coasting along for a minute. Go ahead, call it 'active recovery' — everyone else does.",
			],
			"steady": [
				"{watts} W on {route}. Not exactly breaking the sound barrier, but at least the wheel's turning.",
				"Cruising through ride #{rides} at {watts} W — thrilling stuff for the paint drying nearby.",
				"Steady {watts} W on a {day}. My toaster pulls more wattage, but sure, keep spinning.",
				"Still ticking along on {route}. Surprisingly stubborn for a {day} spin.",
			],
		},
		"de": {
			"start": [
				"Na schau an, das Rad erinnert sich an einem {day} wieder an dich. Schauen wir mal, was {route} dazu sagt.",
				"Fahrt Nummer {rides}! Und immer noch ohne Motor unterwegs auf {route} — mutig.",
				"Endlich eingeklickt auf {route}. Auf dem Schwungrad lag schon fast Staub.",
				"Große Pläne für diesen {day} auf {route}? Mal sehen, ob die Pedale mitspielen.",
			],
			"climb": [
				"{grade}% bergauf und plötzlich wirkt die Kassette verdächtig klein, oder?",
				"{watts} W bei {grade}% — interessante Taktik, mit der Schwerkraft zu verhandeln.",
				"Oh nein, eine {grade}%-Steigung! Schnell, schieb's auf die Kalibrierung!",
				"Mit {watts} W in {grade}% hinein. Der Berg wirkt übrigens noch ziemlich unbeeindruckt.",
			],
			"interval": [
				"Ziel sind {target} W. Besuch die Gegend gern mal, wenn es dir zeitlich passt.",
				"Nächstes Intervall bei {target} W — mit der Grafik verhandeln bringt leider nichts.",
				"Neuer Block! Selbst der ERG-Modus schaut bei {watts} W leicht skeptisch.",
				"{target} W stehen da. Vom bloßen Anstarren wird die Zahl nicht größer.",
			],
			"record": [
				"Moment — ein neuer {record} mit {watts} W?! Prüf mal, ob der Leistungsmesser spinnt!",
				"Na gut, ein neuer {record}. Selbst ein blindes Huhn tritt irgendwann mal {watts} W.",
				"Oha, tatsächlich ein {record}? Jetzt bloß nicht abheben!",
				"Ein neuer {record} auf {route}! Okay, ich geb's zu — das war verdächtig ordentlich.",
			],
			"overtaking": [
				"Glückwunsch, du hast jemanden auf gemütlicher Kaffeefahrt überholt. Soll die Kapelle spielen?",
				"Stark überholt auf {route} — bestimmt genau in dem Moment, als die anderen gerollt sind.",
				"Wow, ein Überholmanöver! Jubel nicht so wild, dass du die nächste Kurve verpasst.",
				"Endlich mal vorbei! Hat ja nur die halbe {route} gedauert.",
			],
			"drinking": [
				"Ah ja, die taktische Trinkpause — der Klassiker, um kurz nicht auf die Watt zu schauen.",
				"Schon wieder an der Flasche? Der Arm hat heute mehr Frequenz als die Kurbel.",
				"Verpflegung wie bei einer Wüstendurchquerung — und das im Wohnzimmer.",
				"Schöner Schluck! Wenigstens das Timing an der Flasche ist erstklassig.",
			],
			"secret": [
				"Sightseeing nach {secret}? Schön zu sehen, dass noch Aufmerksamkeit übrig ist.",
				"Du hast {secret} gefunden! Macht den Ausflugstempo-Stil auf {route} fast wieder wett.",
				"Von {secret} abgelenkt — ehrlich gesagt respektiere ich die Hingabe für Nebenquests.",
				"{secret} erspäht! Nächstes Mal vielleicht auch noch einen größeren Gang erspähen.",
			],
			"easing_off": [
				"Kurze Verschnaufpause? Fair — selbst der Trainer hatte Lust auf eine ruhige Minute.",
				"Tempo rausgenommen, sehe ich. Keine Sorge, hier gibt's eh keinen Preis fürs Leiden.",
				"Ah, umschalten auf Panoramafahrt. Nenn es einfach ‚aktive Erholung‘, machen alle so.",
				"Kurz rollen lassen — absolut in Ordnung, die Kaffeemaschine wartet geduldig.",
			],
			"steady": [
				"{watts} W auf {route}. Die Schallmauer bleibt sicher, aber immerhin dreht sich das Rad.",
				"Fahrt Nummer {rides} bei {watts} W — spannender als Farbe beim Trocknen, knapp.",
				"Konstante {watts} W an einem {day}. Mein Toaster zieht mehr, aber bleib ruhig dran.",
				"Immer noch fleißig auf {route}. Erstaunlich hartnäckig für einen {day}.",
			],
		},
	},
}


static func valid(id: String) -> String:
	return id if id in CHARACTERS else OFF


static func is_active(id: String) -> bool:
	return valid(id) != OFF


static func meta(id: String) -> Dictionary:
	return META.get(valid(id), META[OFF])


static func lang_code(override_lang := "") -> String:
	var l := override_lang if override_lang != "" else TranslationServer.get_locale()
	return "de" if l.to_lower().begins_with("de") else "en"


static func weekday_name(lang: String, weekday_idx := -1) -> String:
	var idx := weekday_idx if weekday_idx >= 0 else int(Time.get_datetime_dict_from_system().get("weekday", 2))
	var names := WEEKDAYS_DE if lang == "de" else WEEKDAYS_EN
	return names[clampi(idx, 0, names.size() - 1)]


## All raw line templates for `character` and `lang` across every moment.
static func all_lines(character: String, lang: String) -> Array[String]:
	var out: Array[String] = []
	var ch := valid(character)
	if not BANK.has(ch):
		return out
	var by_lang: Dictionary = BANK[ch].get(lang, BANK[ch].get("en", {}))
	for m: String in MOMENTS:
		var arr: Array = by_lang.get(m, [])
		for line: Variant in arr:
			out.append(str(line))
	return out


## Lines for one character, language, and moment.
static func moment_lines(character: String, moment: String, lang: String) -> Array[String]:
	var out: Array[String] = []
	var ch := valid(character)
	if not BANK.has(ch):
		return out
	var by_lang: Dictionary = BANK[ch].get(lang, BANK[ch].get("en", {}))
	var arr: Array = by_lang.get(moment, by_lang.get("steady", []))
	for line: Variant in arr:
		out.append(str(line))
	return out


## Picks an unused written line for `(character, moment, lang)`, formats its
## placeholders from `ctx`, and returns `{id, text}` (empty dict if none left).
static func pick_line(character: String, moment: String, lang: String, used_ids: Dictionary, ctx: Dictionary, rng: RandomNumberGenerator = null) -> Dictionary:
	var ch := valid(character)
	if ch == OFF:
		return {}
	var lines := moment_lines(ch, moment, lang)
	var candidates: Array[int] = []
	for i in lines.size():
		var lid := "%s:%s:%d" % [ch, moment, i]
		if not used_ids.has(lid):
			candidates.append(i)
	if candidates.is_empty():
		return {}
	var pick := candidates[rng.randi_range(0, candidates.size() - 1) if rng != null else (randi() % candidates.size())]
	var id := "%s:%s:%d" % [ch, moment, pick]
	return {id = id, text = format_line(lines[pick], lang, ctx)}


## Replaces `{placeholder}` tokens with safe formatted values from `ctx`.
static func format_line(template: String, lang: String, ctx: Dictionary) -> String:
	var day := str(ctx.get("day", weekday_name(lang)))
	var route := str(ctx.get("route", "Indora"))
	var watts := str(roundi(float(ctx.get("power_w", 150.0))))
	var target := str(roundi(float(ctx.get("target_w", float(ctx.get("power_w", 180.0))))))
	var grade := "%.1f" % absf(float(ctx.get("grade_pct", 5.0)))
	var record := str(ctx.get("record_label", "Bestleistung" if lang == "de" else "personal best"))
	var rides := str(maxi(1, int(ctx.get("rides_total", 1))))
	var secret := str(ctx.get("secret_name", "etwas Besonderes" if lang == "de" else "something special"))
	return template \
		.replace("{day}", day) \
		.replace("{route}", route) \
		.replace("{watts}", watts) \
		.replace("{target}", target) \
		.replace("{grade}", grade) \
		.replace("{record}", record) \
		.replace("{rides}", rides) \
		.replace("{secret}", secret)


## Builds an immediate offline post-ride review and next-ride suggestion in the
## chosen character and language, using the numbers calculated by the game.
static func build_offline_review(character: String, summary: Dictionary, lang: String) -> Dictionary:
	var ch := valid(character)
	if ch == OFF:
		return {}
	var de := lang == "de"
	var mins := maxi(1, roundi(float(summary.get("seconds", 0.0)) / 60.0))
	var km := float(summary.get("distance_m", 0.0)) / 1000.0
	var avg_w := roundi(float(summary.get("avg_power_w", 0.0)))
	var ftp := maxi(1, int(summary.get("ftp_w", 200)))
	var climbed := roundi(float(summary.get("climbed_m", 0.0)))
	var recs := int(summary.get("new_records", 0))
	var route := str(summary.get("route", "Indora"))
	var ratio := float(avg_w) / float(ftp)
	var hard := ratio >= 0.82 or mins >= 55 or climbed >= 450
	var short := mins < 20

	var review := ""
	var suggestion := ""
	match ch:
		COMMENTATOR:
			if de:
				review = "Was für ein Finale auf %s: %d Minuten, %.1f km und starke %d W im Schnitt (%d Hm)!" % [route, mins, km, avg_w, climbed]
				if recs > 0:
					review += " Und gleich %d neue Bestleistung%s für die Geschichtsbücher!" % [recs, "en" if recs > 1 else ""]
				suggestion = "Nächste Etappe: Nach diesem Kraftakt erst mal eine lockere Flachetappe zum Ausschütteln." if hard else ("Nächste Etappe: Morgen eine längere Bergankunft — das Publikum will eine Zugabe!" if short else "Nächste Etappe: Ein kurzes Intervall-Feuerwerk oder eine neue Bergwertung.")
			else:
				review = "What a stage on %s: %d minutes, %.1f km, and %d W average (%d m climbed)!" % [route, mins, km, avg_w, climbed]
				if recs > 0:
					review += " Plus %d brand-new personal record%s for the history books!" % [recs, "s" if recs > 1 else ""]
				suggestion = "Next stage idea: a relaxed flat spin to let the legs recover from those fireworks." if hard else ("Next stage idea: come back for a longer summit finish — the crowd wants an encore!" if short else "Next stage idea: try a punchy climb or a crisp interval block next time.")
		FRIENDLY:
			if de:
				review = "Schöne Runde auf %s! %d Minuten, %.1f km und %d W im Schnitt — richtig gut gemacht." % [route, mins, km, avg_w]
				if recs > 0:
					review += " Und sogar %d neue Bestmarke%s dabei!" % [recs, "n" if recs > 1 else ""]
				suggestion = "Tipp fürs nächste Mal: Eine entspannte, flache Genussrunde zum Erholen." if hard else "Tipp fürs nächste Mal: Probier doch mal eine neue Strecke oder ein paar sanfte Hügel."
			else:
				review = "Lovely ride on %s! %d minutes, %.1f km at %d W average — nicely done." % [route, mins, km, avg_w]
				if recs > 0:
					review += " Even grabbed %d new personal best%s along the way!" % [recs, "s" if recs > 1 else ""]
				suggestion = "Next ride idea: keep it light with an easy flat cruise to freshen up." if hard else "Next ride idea: explore a different route or add a gentle climb next time."
		ENCOURAGING:
			if de:
				review = "Starke Einheit auf %s: %d Min, %.1f km, %d W Schnitt und %d Hm — solide Arbeit!" % [route, mins, km, avg_w, climbed]
				if recs > 0:
					review += " %d neue Bestleistung%s bestätigen deinen Fortschritt." % [recs, "en" if recs > 1 else ""]
				suggestion = "Nächste Einheit: Plane eine lockere Regenerationsfahrt ein, damit der Reiz wirkt." if hard else ("Nächste Einheit: Verlängere beim nächsten Mal um 15 Minuten ruhige Grundlage." if short else "Nächste Einheit: Bau ein strukturiertes Intervall-Workout oder einen Anstieg ein.")
			else:
				review = "Solid session on %s: %d min, %.1f km, %d W average, and %d m climbed — strong work!" % [route, mins, km, avg_w, climbed]
				if recs > 0:
					review += " %d new personal best%s prove your training is moving forward." % [recs, "s" if recs > 1 else ""]
				suggestion = "Next session: schedule an easy recovery spin so your legs absorb this work." if hard else ("Next session: stretch it out by 15 minutes of steady endurance next time." if short else "Next session: step up with a structured interval workout or a sustained climb.")
		INSULTING:
			if de:
				review = "%d Minuten, %.1f km und %d W Schnitt auf %s. Nicht weltbewegend, aber immerhin warst du nicht auf dem Sofa." % [mins, km, avg_w, route]
				if recs > 0:
					review += " Und %d neue Bestmarke%s — okay, ich bin ganz minimal beeindruckt." % [recs, "n" if recs > 1 else ""]
				suggestion = "Nächstes Mal: Ausnahmsweise locker ausrollen, damit du nicht wieder über den Berg jammerst." if hard else "Nächstes Mal: Such dir eine steilere Strecke, die Kassette soll auch mal arbeiten."
			else:
				review = "%d minutes, %.1f km, and %d W average on %s. Not breaking any physics laws, but at least you beat the sofa." % [mins, km, avg_w, route]
				if recs > 0:
					review += " And %d new record%s — fine, I'm mildly impressed." % [recs, "s" if recs > 1 else ""]
				suggestion = "Next ride: take an easy spin so you can't blame tired legs next time." if hard else "Next ride: pick a hillier route so your smaller gears remember they exist."
	return {character = ch, review = review, suggestion = suggestion, from_ai = false}
