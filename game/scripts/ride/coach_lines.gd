# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name CoachLines
extends RefCounted
## Written lines and offline post-ride reviews for all four coach/commentator
## characters, authored separately in English, German, French, Italian, and
## Spanish so each sounds natural and funny. Works without any AI connection.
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

const SUPPORTED_LANGS: Array[String] = ["en", "de", "fr", "it", "es"]

const WEEKDAYS_EN := ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
const WEEKDAYS_DE := ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
const WEEKDAYS_FR := ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"]
const WEEKDAYS_IT := ["domenica", "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato"]
const WEEKDAYS_ES := ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"]
const WEEKDAYS := {
	"en": WEEKDAYS_EN,
	"de": WEEKDAYS_DE,
	"fr": WEEKDAYS_FR,
	"it": WEEKDAYS_IT,
	"es": WEEKDAYS_ES,
}

const DEFAULT_RECORD_LABELS := {
	"en": "personal best",
	"de": "Bestleistung",
	"fr": "record personnel",
	"it": "record personale",
	"es": "récord personal",
}
const DEFAULT_SECRET_NAMES := {
	"en": "something special",
	"de": "etwas Besonderes",
	"fr": "quelque chose de spécial",
	"it": "qualcosa di speciale",
	"es": "algo especial",
}

## Separately authored lines per language.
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
		"fr": {
			"start": [
				"Et c'est parti en ce {day} électrique ! Des millions de fans imaginaires sont rivés à {route} !",
				"Le drapeau s'abaisse sur {route} ! Sortie numéro {rides}, et la tension est déjà palpable !",
				"Mesdames et messieurs, bienvenue à la grande finale de ce {day} sur {route} !",
				"Un coureur, un home-trainer, zéro excuse : le mondial des watts du salon est lancé !",
				"Les pédales tournent, le volant chante, et {route} se prépare pour un grand classique.",
				"Dossard numéro un en piste ! Avec {rides} sorties dans les jambes, on sent le grand jour !",
				"Oubliez l'entraînement tranquille : les hélicoptères survolent déjà {route} !",
				"C'est un {day} à écrire la légende sur {route}. Attachez vos ceintures !",
			],
			"climb": [
				"La route se cabre à {grade}% ! C'est ici que les champions se détachent des touristes !",
				"Pente à {grade}% — {watts} W sur les pédales et le public au bord de la route exulte !",
				"Un mur à {grade}% se dresse devant nous ! La gravité vient de déposer réclamation !",
				"À l'assaut du col ! {watts} W dans du {grade}% — du pur théâtre de montagne !",
				"Le pourcentage mord à {grade}% ! La voiture des commissaires peine à suivre le rythme !",
				"Cap vers les sommets ! Chacun de ces {watts} W résonne contre les falaises !",
				"Regardez cette rampe à {grade}% ! On entend presque déjà les cloches des supporters !",
				"Voici la montée décisive ! À {grade}%, fini la tactique, place au pur panache !",
			],
			"interval": [
				"Attaque franche ! Objectif {target} W — le peloton virtuel explose en mille morceaux !",
				"Grosse accélération au programme ! {watts} W pour {target} W visés — du grand art !",
				"Nouveau bloc d'effort ! Le directeur sportif applaudit depuis la voiture suiveuse !",
				"Plein gaz sur la feuille de route ! {watts} W pile sur la cible de {target} W !",
				"Le chrono de l'échappée tourne et les jambes répondent à chaque appel !",
				"Changement de rythme brutal ! Personne dans le groupe n'a vu venir cet intervalle !",
				"Calé au millimètre sur {target} W — une régularité de champion du contre-la-montre !",
			],
			"record": [
				"ARRÊTEZ LES CHRONOS ! Nouveau record personnel à {watts} W ! On réécrit l'histoire !",
				"SCÈNES INCROYABLES ! Ce {record} vient de voler en éclats sous nos yeux !",
				"Quel exploit ! {watts} W et un nouveau {record} — la cabine des commentateurs s'enflamme !",
				"On reparlera de ce {day} pendant des années ! Un tout nouveau {record} au palmarès !",
				"Un coup de tonnerre ! Nouveau {record} à {watts} W — des frissons garantis !",
				"Le livre des records brûle ! {watts} W et un superbe {record} pour la postérité !",
				"Debout pour applaudir ! Ce {record} est sans conteste le moment fort de la saison !",
				"Sensationnel ! Toutes les sorties précédentes s'inclinent devant ce {record} !",
			],
			"overtaking": [
				"Décalage dans le vent et dépassement royal ! Net et sans bavure !",
				"Attaque décisive par l'extérieur ! Encore un rival scotché sur place !",
				"Un clin d'œil et c'est passé ! Zéro hésitation, dix sur dix pour le style !",
				"Ça file à gauche comme un TGV ! Le peloton n'avait aucune réponse !",
				"Placement implacable sur {route} — le sang-froid d'un multiple vainqueur !",
				"Et le dépassement est bouclé ! On a presque entendu l'autre dire « combien de watts ?! »",
				"Belle accélération dans le trafic — les spectateurs agitent leurs casquettes !",
				"Passé avec de la marge ! Voilà comment on domine l'asphalte un {day} !",
			],
			"drinking": [
				"Moment tactique clé : prise du bidon ! Les grands tours se gagnent au ravitaillement !",
				"Une main lâchée, gorgée fluide — le directeur sportif approuve d'un hochement de tête !",
				"Maîtrise totale en zone de ravitaillement, sans perdre une once d'élégance !",
				"Quelle technique au bidon ! Dix sur dix de la part de la tribune de presse !",
				"Pause hydratation tout en calme — même les champions ont besoin d'eau !",
				"Le bidon monte, la foule retient son souffle, et il retrouve son porte-bidon ! Parfait !",
				"Réflexe de vieux briscard : boire avant que les jambes ne réclament. Chapeau !",
			],
			"secret": [
				"Attendez — zoom hélicoptère ! Vous venez de repérer {secret} au bord de la route ?!",
				"Flash spécial de la moto-caméra : {secret} vient d'être découvert sur {route} !",
				"Oubliez les écarts un instant — {secret} vole la vedette à toute la retransmission !",
				"On ne peut pas inventer ça ! L'œil assez vif pour dénicher {secret} en pleine étape !",
				"Stoppez tout ! Nos observateurs confirment en direct : c'est bien {secret} !",
				"Seul un vrai explorateur de {route} trouve {secret} sans cesser de pédaler !",
			],
			"easing_off": [
				"Respiration tactique ! On se redresse pour relâcher les jambes — gestion intelligente.",
				"Le rythme s'apaise un instant. Même les grandes étapes ont leur vallée tranquille.",
				"On lève un peu le pied pour mouliner et garder une cartouche pour la suite.",
				"Petite pause sur {route}. Pas d'urgence — la route ne va pas s'envoler.",
				"Un cran en dessous. Parfois, le geste le plus malin est d'écouter ses jambes.",
				"Récupération calme après l'orage. Le public salue un coureur qui gère son effort.",
				"Une pause bien méritée dans le feu d'artifice. Respirez et profitez du décor !",
			],
			"steady": [
				"Regardez ce rythme sur {route} — {watts} W, régulier comme un métronome en ce {day}.",
				"La sortie numéro {rides} déroule avec classe ! Pas un seul coup de pédale gaspillé.",
				"La caméra s'attarde sur cette allure posée à {watts} W — de la poésie en mouvement.",
				"Un kilomètre de plus avalé sur {route}. Les commentateurs manquent de superlatifs !",
				"Calmement mais sûrement, ça dévore le bitume à {watts} W. Du travail de patron.",
				"S'il y avait un maillot pour rouler un {day} sans faiblir, il serait déjà sur vos épaules !",
				"Belle lumière sur {route}, {watts} W au compteur et maîtrise totale de l'étape.",
			],
		},
		"it": {
			"start": [
				"Che {day} elettrizzante — si parte! Milioni di tifosi incollati a {route}!",
				"Bandiera abbassata su {route}! Uscita numero {rides} al via, e l'atmosfera è già rovente!",
				"Signore e signori, benvenuti alla grande finale di {day} su {route}!",
				"Un ciclista, un rullo, zero scuse: il mondiale dei watt da salotto è ufficialmente iniziato!",
				"I pedali girano, il volano canta e {route} si prepara a una classica indimenticabile.",
				"Pettorale numero uno in pista! Con {rides} uscite nelle gambe si sente odore di impresa!",
				"Dimenticate l'allenamento tranquillo: gli elicotteri sorvolano già {route}!",
				"È di {day} che nascono le leggende su {route}. Allacciate le cinture!",
			],
			"climb": [
				"La strada s'impenna al {grade}%! Qui si distinguono i campioni dai turisti!",
				"Si sale al {grade}% — {watts} W sui pedali e il pubblico lungo le transenne impazzisce!",
				"Un muro al {grade}% davanti a noi! La gravità ha appena presentato reclamo!",
				"Attacco alla salita! {watts} W contro un {grade}% — puro teatro d'alta montagna!",
				"La pendenza morde al {grade}%! L'ammiraglia fatica a tenere questa cadenza!",
				"Verso le vette! Ogni singolo watt di quei {watts} W rimbomba sulle pareti rocciose!",
				"Guardate che rampa al {grade}%! Si sentono quasi i campanacci dei tifosi!",
				"Ecco la salita decisiva! Al {grade}% sparisce la tattica e resta solo la grinta!",
			],
			"interval": [
				"Scatto secco! Obiettivo {target} W — il gruppo virtuale si sbriciola alle spalle!",
				"Fiammata da manuale! {watts} W su un target di {target} W — furia da cronoman!",
				"Nuovo blocco di lavoro! Il direttore sportivo applaude dal finestrino dell'ammiraglia!",
				"A tutta secondo tabella! {watts} W precisi sull'obiettivo di {target} W!",
				"Il cronometro della fuga corre e le gambe rispondono a ogni singola chiamata!",
				"Cambio di ritmo improvviso! Nessuno nel gruppo si aspettava questo intervallo!",
				"Incollato a {target} W — una regolarità da vero fuoriclasse delle prove contro il tempo!",
			],
			"record": [
				"FERMATE I CRONOMETRI! Nuovo record personale a {watts} W! Riscrivete i libri di storia!",
				"SCENE INCREDIBILI! Quel {record} è appena andato in mille pezzi!",
				"Clamoroso! {watts} W e un nuovo {record} — in cabina di commento volano le cuffie!",
				"Oggi è {day}, e se ne parlerà per anni! Un nuovo {record} negli annali!",
				"Un fulmine a ciel sereno! Nuovo {record} a {watts} W — brividi veri!",
				"L'albo d'oro è in fiamme! {watts} W e un fiammante {record} da incorniciare!",
				"Tutti in piedi ad applaudire! Questo {record} è la perla assoluta della stagione!",
				"Spettacolare! Tutte le uscite precedenti si inchinano a questo mostruoso {record}!",
			],
			"overtaking": [
				"Fuori scia nel vento e sorpasso pulito! Più liscio dell'asfalto appena steso!",
				"Attenzione, mossa decisa all'esterno! Un altro rivale lasciato a guardare la ruota!",
				"Un battito di ciglia ed è fatta! Sorpasso netto, zero esitazioni, massimo stile!",
				"Passaggio a sinistra come un treno espresso! Il gruppo non ha avuto scampo!",
				"Posizionamento impeccabile su {route} — la freddezza di un pluricampione!",
				"Sorpasso completato! Sembrava di sentirli mormorare «ma quanti watt erano?!»",
				"Progressione decisa nel traffico — i tifosi a bordo strada sventolano i cappellini!",
				"Superati con ampio margine! Così si comanda l'asfalto di {day}!",
			],
			"drinking": [
				"Momento tattico chiave: mano alla borraccia! I grandi giri si vincono idratandosi!",
				"Una mano dal manubrio e sorso perfetto — il direttore sportivo approva solennemente!",
				"Maestro del rifornimento! Un sorso in corsa senza perdere un briciolo di eleganza!",
				"Che tecnica con la borraccia! Dieci e lode dalla tribuna stampa!",
				"Pausa idratazione con calma olimpica — anche i campioni hanno bisogno d'acqua!",
				"Su la borraccia, fiato sospeso, e rientra precisa nel portaborraccia! Impeccabile!",
				"Mossa da veterano: bere prima che le gambe lo chiedano. Applausi!",
			],
			"secret": [
				"Fermi tutti — zoom dall'elicottero! Avete appena avvistato {secret} a bordo strada?!",
				"Notizia flash dalla moto-ripresa: scoperto {secret} lungo {route}!",
				"Dimenticate i distacchi per un secondo — {secret} ha rubato tutta la scena!",
				"Roba da non credere! Occhio così acuto da scovare {secret} in piena tappa!",
				"Alt! I nostri inviati confermano in diretta: c'è davvero {secret}!",
				"Solo un vero esploratore di {route} trova {secret} senza smettere di pedalare!",
			],
			"easing_off": [
				"Respiro tattico! Ci si alza sul busto per sciogliere le gambe — gestione da manuale.",
				"Ritmo più morbido per un attimo. Anche le grandi tappe hanno una valle tranquilla.",
				"Si alleggerisce la pedalata per rifiatare e tenere una cartuccia per il finale.",
				"Un momento di respiro su {route}. Nessuna fretta — la strada non scappa.",
				"Un rapporto più agile. A volte la scelta più saggia in corsa è ascoltare le gambe.",
				"Recupero sereno dopo la tempesta. Il pubblico rispetta chi sa dosare le forze.",
				"Pausa meritata tra i fuochi d'artificio. Respira bene e goditi il panorama!",
			],
			"steady": [
				"Guarda che ritmo su {route} — {watts} W, regolare come un orologio.",
				"L'uscita numero {rides} fila via alla grande! Non una sola pedalata sprecata.",
				"La regia indugia su questa azione fluida a {watts} W — pura poesia in movimento.",
				"Un altro chilometro messo in cascina su {route}. I cronisti finiscono gli aggettivi!",
				"Silenziosamente, si divora l'asfalto a {watts} W. Così si costruiscono le grandi tappe.",
				"Se ci fosse una maglia per presentarsi di {day} e fare il proprio dovere, sarebbe già tua!",
				"Bella luce su {route}, {watts} W sul display e pieno controllo della tappa.",
			],
		},
		"es": {
			"start": [
				"¡Y arrancamos en este {day} electrizante! ¡Millones de fans imaginarios pegados a {route}!",
				"¡Cae la bandera en {route}! ¡Salida número {rides} en marcha y el ambiente ya ruge!",
				"¡Damas y caballeros, bienvenidos a la gran final de este {day} en {route}!",
				"Un ciclista, un rodillo, cero excusas: ¡empieza el mundial de vatios de salón!",
				"Giran los pedales, canta el volante y {route} se prepara para una clásica inolvidable.",
				"¡Dorsal número uno en rampa! ¡Con {rides} salidas en las piernas se huele la épica!",
				"Olvidad el rodaje tranquilo: ¡los helicópteros ya sobrevuelan {route}!",
				"En un {day} así se forjan leyendas sobre {route}. ¡Abrochaos los cinturones!",
			],
			"climb": [
				"¡La carretera se empina al {grade}%! ¡Aquí se separan los aspirantes de los turistas!",
				"Subimos al {grade}% — ¡{watts} W en los pedales y el público en las vallas enloquece!",
				"¡Muro del {grade}% por delante! ¡La gravedad acaba de presentar una protesta formal!",
				"¡Al ataque en el puerto! {watts} W contra un {grade}% — ¡puro teatro de montaña!",
				"¡La rampa muerde al {grade}%! ¡El coche de los comisarios apenas sigue esta cadencia!",
				"¡Rumbo a las cumbres! ¡Cada uno de esos {watts} W retumba en los acantilados!",
				"¡Mirad esa rampa del {grade}%! ¡Casi se oyen ya los cencerros de la afición!",
				"¡Llega el puerto decisivo! ¡Al {grade}% sobra la táctica y manda el puro coraje!",
			],
			"interval": [
				"¡Lanza el ataque! Objetivo {target} W — ¡el pelotón virtual salta por los aires!",
				"¡Cambio de ritmo brutal! {watts} W sobre un objetivo de {target} W — ¡de manual!",
				"¡Nuevo bloque de esfuerzo! ¡El director se asoma por la ventanilla aplaudiendo!",
				"¡Gas a fondo según el guion! ¡{watts} W clavados en la marca de {target} W!",
				"¡El reloj de la escapada corre y las piernas responden a cada llamada!",
				"¡Acelerón inesperado! ¡Nadie en el grupo ha visto venir este intervalo!",
				"Clavado en la línea de {target} W — ¡precisión de campeón de contrarreloj!",
			],
			"record": [
				"¡PARAD LOS CRONOS! ¡Nuevo récord personal a {watts} W! ¡Reescribid los libros de historia!",
				"¡ESCENAS HISTÓRICAS! ¡Ese {record} acaba de saltar en mil pedazos!",
				"¡Increíble! {watts} W y nuevo {record} — ¡en la cabina han volado los auriculares!",
				"¡De este {day} se hablará durante décadas! ¡Nuevo {record} grabado en la clasificación!",
				"¡Un rayo caído del cielo! Nuevo {record} con {watts} W — ¡piel de gallina!",
				"¡El libro de récords arde! ¡{watts} W y un flamante {record} para el salón de la fama!",
				"¡Todos en pie para aplaudir! ¡Ese {record} es la actuación de la temporada!",
				"¡Sensacional! ¡Todas las salidas anteriores se rinden ante este monstruoso {record}!",
			],
			"overtaking": [
				"¡Sale al viento y adelanta con clase! ¡Más suave que asfalto recién estrenado!",
				"¡Ojo, ataque decidido por fuera! ¡Otro rival mirando la rueda trasera!",
				"¡Parpadeas y te lo pierdes! ¡Adelantamiento limpio, cero dudas, diez en estilo!",
				"¡Pasando por la izquierda como un expreso! ¡El grupo no ha tenido respuesta!",
				"Colocación impecable en {route} — ¡el temple de un campeón consagrado!",
				"¡Y maniobra completada! Casi se ha oído al rival murmurar «¡¿cuántos vatios eran?!»",
				"Gran adelantamiento entre el tráfico — ¡la afición agita las gorras en la cuneta!",
				"¡Superados con margen de sobra! ¡Así se domina el asfalto un {day}!",
			],
			"drinking": [
				"Momento táctico clave: ¡mano al bidón! ¡Las grandes vueltas se ganan hidratándose!",
				"Una mano fuera del manillar y trago impecable — ¡el director asiente satisfecho!",
				"¡Maestría en zona de avituallamiento! ¡Un trago en marcha sin perder elegancia!",
				"¡Qué técnica con el bidón! ¡Un diez rotundo desde la tribuna de prensa!",
				"Pausa de hidratación con total calma — ¡hasta los campeones necesitan agua!",
				"Sube el bidón, la grada contiene el aliento, ¡y vuelve perfecto al portabidón!",
				"Oficio de veterano: beber antes de que las piernas lo pidan. ¡Chapeau!",
			],
			"secret": [
				"¡Un momento — zoom de helicóptero! ¡¿Acabas de avistar {secret} junto a la carretera?!",
				"Última hora desde la moto-cámara: ¡han descubierto {secret} en {route}!",
				"Olvidad las diferencias un segundo — ¡{secret} ha robado toda la emisión!",
				"¡Esto no tiene guion! ¡Ojo clínico para descubrir {secret} en plena etapa!",
				"¡Quieto todo el mundo! Nuestros enlaces confirman en directo: ¡es {secret}!",
				"¡Solo un verdadero explorador de {route} encuentra {secret} sin dejar de pedalear!",
			],
			"easing_off": [
				"¡Respiro táctico! Erguirse un poco para soltar piernas — gestión inteligente.",
				"Baja un punto el ritmo. Hasta las grandes etapas tienen un valle tranquilo.",
				"Se afloja el paso para soltar cadencia y guardar una bala para el final.",
				"Tomando aire en {route}. Sin prisas ni pánico — la carretera no se va a mover.",
				"Un punto menos de gas. A veces lo más valiente en carrera es escuchar las piernas.",
				"Recuperación serena tras la tormenta. La afición respeta a quien regula bien.",
				"Pausa merecida entre los fuegos artificiales. ¡Respira hondo y disfruta la vista!",
			],
			"steady": [
				"Mira ese ritmo en {route} — {watts} W, constante como un reloj en este {day}.",
				"¡La salida número {rides} rueda con gran estilo! Ni una sola pedalada en vano.",
				"La cámara se queda con este pedaleo firme a {watts} W — pura poesía en movimiento.",
				"Otro kilómetro más en {route}. ¡A los comentaristas se nos acaban los elogios!",
				"Devorando asfalto en silencio a {watts} W. Así se construyen las grandes etapas.",
				"Si hubiera un maillot por salir un {day} y cumplir, ¡ya llevaría tu nombre!",
				"Buena luz en {route}, {watts} W en el marcador y dominio total de la etapa.",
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
		"fr": {
			"start": [
				"Super de te voir sur le vélo aujourd'hui ! Profite de {route} à ton rythme.",
				"Bon {day} ! On se met en route tranquillement sur {route} pour chauffer les jambes.",
				"Ravi de te retrouver pour la sortie n°{rides} ! Installe-toi bien sur {route}.",
				"Bravo d'être monté en selle — pas de pression, juste une belle sortie sur {route}.",
			],
			"climb": [
				"Petite côte à {grade}% — trouve un braquet confortable et mouline en souplesse.",
				"C'est parti pour ces {grade}% ! Vas-y tranquille, la vue en haut en vaut la peine.",
				"Jolie montée à {grade}%. Relâche les épaules et respire calmement.",
				"{watts} W dans du {grade}% — tu gères cette bosse avec une belle aisance.",
			],
			"interval": [
				"Nouveau bloc en approche — vise autour de {target} W tout en restant détendu.",
				"Voici l'étape suivante à {target} W. Un coup de pédale fluide la fait passer vite.",
				"Beau rythme sur cet intervalle ! Reste à l'aise et régulier.",
				"On passe au segment suivant — cale-toi vers {target} W au feeling.",
			],
			"record": [
				"Ouah, bravo ! Un nouveau {record} à {watts} W — tu peux vraiment être fier !",
				"Regarde ça — nouveau {record} ! Toutes ces sorties portent leurs fruits.",
				"Super boulot ! {watts} W et un tout nouveau {record} dans la poche !",
				"Quel beau moment — un nouveau {record} décroché juste là sur {route} !",
			],
			"overtaking": [
				"Joli dépassement bien propre ! Toujours agréable de filer sur {route}.",
				"Passé en douceur ! De la marge et un petit signe amical au passage.",
				"Tu glisses devant eux — les jambes sont clairement en forme aujourd'hui !",
				"Et ça passe ! Tout a l'air super fluide.",
			],
			"drinking": [
				"Bonne idée cette gorgée — bien s'hydrater rend tout plus agréable.",
				"Santé ! Bon réflexe de garder le niveau d'eau au top.",
				"Malin de boire avant même de sentir la soif arriver.",
				"Contrôle hydratation réussi haut la main !",
			],
			"secret": [
				"Oh, l'œil vif ! Tu as repéré {secret} !",
				"Haha, regarde par là — {secret} ! Toujours sympa de trouver les détails cachés.",
				"Belle trouvaille ! {secret} est une des chouettes surprises de {route}.",
				"Tu as trouvé {secret} ! Un joli souvenir pour la sortie du jour.",
			],
			"easing_off": [
				"Tout en douceur — rien de mal à souffler dès que tu en as envie.",
				"Bonne idée de relâcher un peu. Tourne les jambes léger et profite.",
				"Prendre un moment cool fait partie d'une bonne sortie. Prends ton temps.",
				"Tranquille — laisse les jambes souffler et profite du paysage.",
			],
			"steady": [
				"Super rythme régulier sur {route} à {watts} W — on est bien, non ?",
				"Belle balade tranquille en ce {day} ! Bonne compagnie et bonne cadence.",
				"Tu tiens un très agréable {watts} W — savoure simplement le moment.",
				"Tout est détendu et fluide à {watts} W. Continue d'en profiter !",
			],
		},
		"it": {
			"start": [
				"Bello vederti in sella oggi! Goditi {route} con il tuo ritmo.",
				"Buon giro di {day}! Entriamo con calma su {route} e scaldiamo bene le gambe.",
				"Bentornato per l'uscita n. {rides}! Mettiti comodo e goditi {route}.",
				"Ottima scelta salire in bici oggi — nessuna fretta, solo una bella pedalata su {route}.",
			],
			"climb": [
				"Un po' di salita al {grade}% — trova un rapporto comodo e pedala agile.",
				"Su per questa rampa al {grade}%! Con calma, la vista in cima ripaga sempre.",
				"Bella salitella al {grade}%. Spalle rilassate e respiro tranquillo.",
				"{watts} W su un {grade}% — stai affrontando questa salita con grande scioltezza.",
			],
			"interval": [
				"Nuovo blocco in arrivo — punta intorno a {target} W restando rilassato.",
				"Ecco il prossimo passo a {target} W. Con una pedalata fluida vola via.",
				"Bel ritmo in questo intervallo! Tienilo comodo e costante.",
				"Si passa al segmento successivo — assestati verso {target} W a sensazione.",
			],
			"record": [
				"Wow, grande! Un nuovo {record} a {watts} W — puoi esserne davvero fiero!",
				"Guarda lì — nuovo {record}! Tutte queste uscite stanno dando i loro frutti.",
				"Ottimo lavoro! {watts} W e un nuovo {record} messo in tasca!",
				"Che colpaccio — un nuovo {record} proprio qui su {route}!",
			],
			"overtaking": [
				"Bel sorpasso pulito! È sempre piacevole sfilare così su {route}.",
				"Sorpasso fluido! Tanto spazio e un saluto amichevole al passaggio.",
				"Via lisci davanti a loro — oggi le gambe girano proprio bene!",
				"Passati alla grande! Sembri super sciolto oggi.",
			],
			"drinking": [
				"Ottima idea un sorso d'acqua — restare idratati fa stare subito meglio.",
				"Alla salute! Bel promemoria per tenere sempre pieno il serbatoio.",
				"Scelta furba bere prima ancora di sentire sete.",
				"Controllo idratazione superato a pieni voti!",
			],
			"secret": [
				"Oh, che occhio! Hai avvistato {secret}!",
				"Haha, guarda laggiù — {secret}! È sempre divertente scovare i dettagli nascosti.",
				"Bella scoperta! {secret} è una delle sorprese più carine su {route}.",
				"Hai trovato {secret}! Un bel ricordo per l'uscita di oggi.",
			],
			"easing_off": [
				"Con calma — non c'è nulla di male a tirare il fiato quando ti va.",
				"Ottima scelta alleggerire un po'. Pedala leggero e goditi il tratto.",
				"Prendersi un momento rilassato fa parte di un bel giro. Fai con comodo.",
				"Piano piano — lascia rifiatare le gambe e goditi il panorama.",
			],
			"steady": [
				"Bellissima andatura costante su {route} a {watts} W — si sta bene, vero?",
				"Bel giro tranquillo di {day}! Buona compagnia e ottimo ritmo.",
				"Stai tenendo dei piacevolissimi {watts} W — goditi la pedalata.",
				"Tutto scorre rilassato e fluido a {watts} W. Continua così!",
			],
		},
		"es": {
			"start": [
				"¡Qué gusto verte en la bici hoy! Disfruta de {route} a tu ritmo.",
				"¡Buen {day}! Empecemos suave en {route} para ir calentando las piernas.",
				"¡Bienvenido de vuelta en la salida n.º {rides}! Ponte cómodo en {route}.",
				"Qué bien que te hayas subido hoy — sin prisas, solo un buen paseo por {route}.",
			],
			"climb": [
				"Una subidita del {grade}% — busca un desarrollo cómodo y pedalea suelto.",
				"¡Arriba por esta rampa del {grade}%! Sin prisas, las vistas arriba merecen la pena.",
				"Buena cuesta del {grade}%. Hombros relajados y respiración tranquila.",
				"{watts} W en un {grade}% — estás llevando esta subida como un profesional.",
			],
			"interval": [
				"Nuevo bloque a la vista — apunta cerca de {target} W y mantente relajado.",
				"Aquí viene el siguiente tramo a {target} W. Con pedaleo fluido pasa volando.",
				"¡Buen ritmo en este intervalo! Mantenlo cómodo y constante.",
				"Pasamos al siguiente segmento — acomódate en torno a {target} W a tu aire.",
			],
			"record": [
				"¡Guau, genial! Un nuevo {record} con {watts} W — ¡puedes estar bien orgulloso!",
				"Mira eso — ¡nuevo {record}! Todas esas salidas están dando fruto.",
				"¡Gran trabajo! ¡{watts} W y un nuevo {record} en el bolsillo!",
				"¡Menudo momento — un nuevo {record} aquí mismo en {route}!",
			],
			"overtaking": [
				"¡Qué adelantamiento tan limpio! Siempre sienta bien pasar así en {route}.",
				"¡Pase suave! Con espacio de sobra y saludo cordial al cruzar.",
				"Pasándolos con facilidad — ¡se nota que hoy las piernas responden!",
				"¡Adelante! Se te ve súper fluido sobre la bici.",
			],
			"drinking": [
				"Buena idea ese trago — hidratarse bien hace que todo vaya mejor.",
				"¡Salud! Buen recordatorio para mantener el agua al día.",
				"Muy listo beber antes incluso de notar sed.",
				"¡Control de hidratación superado con nota!",
			],
			"secret": [
				"¡Uy, qué buen ojo! ¡Has visto {secret}!",
				"Jaja, mira allí — ¡{secret}! Siempre mola encontrar detalles escondidos.",
				"¡Buen hallazgo! {secret} es una de las mejores sorpresas de {route}.",
				"¡Has encontrado {secret}! Un recuerdo simpático para la salida de hoy.",
			],
			"easing_off": [
				"Suave y tranquilo — no pasa nada por tomarse un respiro cuando apetece.",
				"Buena decisión aflojar un poco. Pedalea ligero y disfruta del tramo.",
				"Un rato relajado forma parte de una buena salida. Tómate el tiempo que quieras.",
				"Con calma — deja que las piernas descansen y disfruta del paisaje.",
			],
			"steady": [
				"Qué pedaleo tan agradable en {route} a {watts} W — se está genial, ¿verdad?",
				"¡Rodando a gusto en este {day}! Buena compañía y buen ritmo.",
				"Manteniendo unos muy cómodos {watts} W — solo disfruta del paseo.",
				"Todo se ve relajado y fluido a {watts} W. ¡Sigue disfrutando!",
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
		"fr": {
			"start": [
				"Faisons de ce {day} une belle séance ! Pédalage fluide dès les premiers mètres de {route}.",
				"Sortie n°{rides} lancée ! Posture solide, souffle posé, et maîtrise {route} aujourd'hui.",
				"Belle séance devant toi sur {route}. Trouve ton rythme et fais confiance à tes jambes.",
				"Tu es en selle — le plus dur est fait. Place à une sortie propre sur {route} !",
			],
			"climb": [
				"Pente à {grade}% devant — garde une bonne cadence et pousse régulièrement !",
				"C'est l'heure de grimper ! {watts} W dans du {grade}% — respire profond, reste en rythme.",
				"Aborde ce {grade}% avec patience. Un effort régulier vient à bout de chaque col !",
				"Solide sur ce {grade}% à {watts} W ! Chaque mètre grimpé te rend plus fort.",
			],
			"interval": [
				"Verrouille {target} W ! Reste concentré, mains souples, et boucle ce bloc proprement.",
				"Nouvel intervalle : cible {target} W. Tu as le moteur pour ça — tiens bon !",
				"Pile dans le ton à {watts} W ! Souffle maîtrisé, cadence nette jusqu'au bout.",
				"Reste calé sur ce palier — c'est ici que se construit la vraie forme !",
			],
			"record": [
				"Boum ! Nouveau {record} à {watts} W ! Le travail paie sous tes yeux !",
				"Nouveau {record} validé ! Tu viens de repousser ton propre plafond — bravo !",
				"{watts} W et un tout nouveau {record} ! Continue de croire en tes jambes !",
				"Assuré ! Un nouveau {record} sur {route} — savoure ce progrès !",
			],
			"overtaking": [
				"Beau dépassement ! Tiens ta ligne et emporte cet élan avec toi.",
				"Belle différence de vitesse — manœuvre propre sur {route} !",
				"Tu passes avec autorité ! Ta gestion d'allure paie vraiment.",
				"Dépassement net ! Reste compact, fluide et garde le cap.",
			],
			"drinking": [
				"Bonne gestion ! Des gorgées régulières gardent ta puissance intacte jusqu'au bout.",
				"Bon réflexe — anticiper l'hydratation protège tes watts en fin de sortie.",
				"Bien vu pour le bidon. Bien s'hydrater fait la moitié de la performance.",
				"Bon timing pour boire — garde le réservoir plein !",
			],
			"secret": [
				"Regard affûté même à bonne allure — tu as repéré {secret} !",
				"Découverte bonus : {secret} ! Belle vigilance sur {route}.",
				"Bien vu d'avoir repéré {secret} sans perdre ton rythme !",
				"Tu as trouvé {secret} ! Un petit sourire et on continue de rouler.",
			],
			"easing_off": [
				"Bon réflexe de relâcher. Bien récupérer permet de revenir plus fort.",
				"Mouline tranquille et recale-toi — écouter son corps est signe d'intelligence.",
				"Prends le souffle dont tu as besoin. La qualité bat toujours l'entêtement.",
				"Pédalage léger, grandes inspirations. Récupère bien et roule à ton juste rythme.",
			],
			"steady": [
				"Solides {watts} W sur {route} ! Cette régularité bâtit une vraie endurance.",
				"Bien calé en ce {day} ! Cadence fluide, {watts} W stables — du travail d'école.",
				"Tu mets de vrais points en banque en ce moment à {watts} W.",
				"Reste souple et patient sur {route} — tu roules avec une vraie maîtrise.",
			],
		},
		"it": {
			"start": [
				"Rendiamo questo giro di {day} speciale! Pedalata fluida fin dal primo metro su {route}.",
				"Uscita n. {rides} al via! Postura salda, respiro regolare e domina {route} oggi.",
				"Ottima sessione in arrivo su {route}. Trova il tuo ritmo e fidati delle gambe.",
				"Sei salito in sella — la parte più dura è fatta. Ora una bella uscita su {route}!",
			],
			"climb": [
				"Pendenza al {grade}% davanti — tieni alta la cadenza e spingi con continuità!",
				"Si sale! {watts} W sul {grade}% — busto aperto, respira profondo, resta in ritmo.",
				"Affronta questo {grade}% con pazienza. La spinta regolare vince ogni salita!",
				"Gran lavoro sul {grade}% a {watts} W! Ogni metro di salita ti rende più forte.",
			],
			"interval": [
				"Aggancia {target} W! Resta concentrato, presa rilassata e chiudi bene questo blocco.",
				"Nuovo intervallo: target {target} W. Hai il motore per farlo — tienilo stabile!",
				"Perfetto sul passo a {watts} W! Respiro controllato, cadenza pulita fino in fondo.",
				"Resta centrato su questo tratto — è qui che si costruisce la vera forma!",
			],
			"record": [
				"Boom! Nuovo {record} a {watts} W! È il frutto del tuo impegno!",
				"Nuovo {record} in cassaforte! Hai appena alzato la tua asticella — grande prova!",
				"{watts} W e un fiammante {record}! Continua a credere in queste gambe!",
				"Centrato! Un nuovo {record} su {route} — goditi questo traguardo!",
			],
			"overtaking": [
				"Gran sorpasso! Tieni la linea e porta avanti questo slancio.",
				"Ottima differenza di passo — passaggio pulito su {route}!",
				"Passi con autorità! La tua gestione del ritmo sta pagando.",
				"Sorpasso netto! Resta composto, fluido e continua a spingere.",
			],
			"drinking": [
				"Gestione intelligente! Sorsi regolari tengono alta la potenza fino al traguardo.",
				"Ottima abitudine — anticipare l'idratazione salva i watt nel finale.",
				"Bel gesto alla borraccia. Idratarsi bene è metà della prestazione.",
				"Tempismo perfetto per bere — tieni sempre pieno il serbatoio!",
			],
			"secret": [
				"Occhio lucido anche in velocità — hai avvistato {secret}!",
				"Scoperta bonus: {secret}! Grande attenzione lungo {route}.",
				"Bel colpo notare {secret} senza perdere il ritmo!",
				"Hai trovato {secret}! Un sorriso di premio e avanti così.",
			],
			"easing_off": [
				"Ottima sensibilità ad alleggerire. Recuperare bene ti fa tornare più forte.",
				"Pedala agile e resetta — ascoltare il corpo è da atleti intelligenti.",
				"Prenditi il respiro che serve. La qualità batte sempre la testardaggine.",
				"Gamba leggera, respiri profondi. Recupera bene e vai al passo giusto per te.",
			],
			"steady": [
				"Solidissimi {watts} W su {route}! Questa costanza costruisce vera forma.",
				"Concentrato anche di {day}! Cadenza fluida, {watts} W stabili — fondo da manuale.",
				"Stai mettendo fieno vero in cascina proprio ora a {watts} W.",
				"Resta sciolto e paziente su {route} — oggi pedali con grande controllo.",
			],
		},
		"es": {
			"start": [
				"¡Hagamos que este {day} cuente! Pedaleo fluido desde el primer metro en {route}.",
				"¡Salida n.º {rides} en marcha! Buena postura, respiración firme y a dominar {route}.",
				"Gran sesión por delante en {route}. Entra en ritmo y confía en tus piernas.",
				"Ya te has subido — lo más difícil está hecho. ¡A por una gran ruta en {route}!",
			],
			"climb": [
				"Rampa del {grade}% por delante — ¡mantén la cadencia viva y empuja constante!",
				"¡Hora de escalar! {watts} W al {grade}% — respira hondo y mantén el compás.",
				"Ataca este {grade}% con paciencia. ¡La fuerza constante vence cualquier puerto!",
				"¡Gran trabajo al {grade}% con {watts} W! Cada metro ganado te hace más fuerte.",
			],
			"interval": [
				"¡Fija esos {target} W! Concentrado, manos relajadas y clava este bloque.",
				"Nuevo intervalo: objetivo {target} W. Tienes motor para esto — ¡sostenlo firme!",
				"¡Justo en el sitio a {watts} W! Respiración controlada y cadencia limpia al final.",
				"Mantén el foco en este tramo — ¡aquí es donde se gana forma de verdad!",
			],
			"record": [
				"¡Bum! ¡Nuevo {record} con {watts} W! ¡El trabajo duro dando resultados!",
				"¡Nuevo {record} asegurado! Acabas de subir tu propio listón — ¡gran esfuerzo!",
				"¡{watts} W y un flamante {record}! ¡Sigue creyendo en lo que dan estas piernas!",
				"¡Lo has clavado! Un nuevo {record} en {route} — ¡disfruta el logro!",
			],
			"overtaking": [
				"¡Gran adelantamiento! Mantén tu trazada y aprovecha esa inercia.",
				"Buena diferencia de velocidad — ¡pase limpio en {route}!",
				"¡Pasando con autoridad! Tu gestión del ritmo está dando frutos.",
				"¡Adelantamiento limpio! Compacto, fluido y a seguir rodando.",
			],
			"drinking": [
				"¡Buena estrategia! Tragos constantes mantienen tu potencia viva hasta el final.",
				"Buen hábito — adelantarte a la sed cuida tus vatios en el cierre.",
				"Bien por el bidón. Hidratarse bien es media actuación.",
				"¡Buen momento para beber — mantén el depósito lleno!",
			],
			"secret": [
				"Vista aguda incluso con ritmo — ¡has visto {secret}!",
				"Descubrimiento extra: ¡{secret}! Gran atención en {route}.",
				"¡Bien visto detectar {secret} sin perder el compás!",
				"¡Has encontrado {secret}! Regálate una sonrisa y sigue rodando.",
			],
			"easing_off": [
				"Buen criterio al aflojar. Recuperar bien es lo que te hace volver más fuerte.",
				"Pedalea suave y reinicia — escuchar al cuerpo es señal de buen deportista.",
				"Tómate el respiro que necesites. La calidad siempre vence a la terquedad.",
				"Giro ligero, respiraciones hondas. Recupera bien y rueda al paso que toque.",
			],
			"steady": [
				"¡Sólidos {watts} W en {route}! Esa constancia construye fondo de verdad.",
				"¡Concentrado este {day}! Cadencia fluida, {watts} W firmes — resistencia de manual.",
				"Estás metiendo ahorro real en la hucha del entrenamiento a {watts} W.",
				"Sigue fluido y paciente en {route} — hoy ruedas con verdadero control.",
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
		"fr": {
			"start": [
				"Tiens, le vélo s'est souvenu que tu existais un {day}. Voyons combien dure {route}.",
				"Sortie n°{rides} ! Toujours pas compris que {route} est plus simple avec un moteur ?",
				"Enfin clipsé sur {route}. Le volant commençait à prendre la poussière.",
				"Grands projets pour ce {day} sur {route} ? Voyons si les pédales sont d'accord.",
			],
			"climb": [
				"{grade}% de montée et soudain la cassette a l'air beaucoup trop petite, non ?",
				"{watts} W dans du {grade}% — stratégie audacieuse que de négocier avec la gravité.",
				"Oh non, une pente à {grade}% ! Vite, accuse le calibrage du home-trainer !",
				"Grimper à {watts} W dans du {grade}%. La côte n'est pas du tout impressionnée.",
			],
			"interval": [
				"La cible est à {target} W. N'hésite pas à passer dans le quartier à l'occasion.",
				"Prochain intervalle à {target} W — inutile de négocier avec la courbe.",
				"Nouveau bloc ! Même le mode ERG a l'air sceptique devant {watts} W.",
				"{target} W à l'écran. Les fixer du regard ne les fait pas monter.",
			],
			"record": [
				"Attends — un nouveau {record} à {watts} W ?! Vérifie si le capteur ne bugge pas !",
				"Bon, d'accord, un nouveau {record}. Même une horloge cassée atteint {watts} W un jour.",
				"Tiens, un vrai {record} ? N'attrape pas la grosse tête non plus.",
				"Un nouveau {record} sur {route} ! J'avoue, c'était d'un niveau presque agaçant.",
			],
			"overtaking": [
				"Bravo, tu as doublé quelqu'un en balade café. Tu veux une fanfare ?",
				"Regarde-toi doubler sur {route} — pile au moment où ils étaient en roue libre.",
				"Ouah, un dépassement ! Ne fête pas ça au point de rater le prochain virage.",
				"Enfin un dépassement ! Il n'aura fallu que la moitié de {route} pour oser.",
			],
			"drinking": [
				"Ah oui, la pause eau tactique — grand classique pour ne plus regarder les watts.",
				"Déjà au bidon ? Ton bras fait plus de cadence que le pédalier.",
				"Tu t'hydrates comme pour traverser le Sahara, alors que tu es dans le salon.",
				"Jolie gorgée ! Au moins, ta technique de coude est de niveau mondial.",
			],
			"secret": [
				"Tu fais du tourisme pour {secret} ? Bien de savoir qu'il te reste de l'attention.",
				"Tu as trouvé {secret} ! Ça compense presque ton allure de balade sur {route}.",
				"Distrait par {secret} — franchement, je respecte ton amour des quêtes annexes.",
				"Tu as vu {secret} ! La prochaine fois, repère aussi un plus gros braquet.",
			],
			"easing_off": [
				"Une petite pause ? C'est de bonne guerre — même le home-trainer voulait une sieste.",
				"On relâche les pédales, je vois. Rassure-toi, le canapé ne bouge pas non plus.",
				"Ah, passage en mode panoramique. Franchement malin — aucun prix pour souffrir.",
				"Petite roue libre. Vas-y, appelle ça « récup active » — tout le monde fait pareil.",
			],
			"steady": [
				"{watts} W sur {route}. Pas de quoi passer le mur du son, mais la roue tourne.",
				"Sortie n°{rides} à {watts} W — presque aussi palpitant que regarder sécher la peinture.",
				"{watts} W stables un {day}. Mon grille-pain tire plus, mais continue de tourner.",
				"Toujours en train d'avancer sur {route}. Étonnamment têtu pour un {day}.",
			],
		},
		"it": {
			"start": [
				"Guarda, la bici si è ricordata di te di {day}. Vediamo quanto dura {route}.",
				"Uscita n. {rides}! Ancora non hai capito che {route} è più facile col motore?",
				"Finalmente agganciato su {route}. Il volano stava iniziando a prendere polvere.",
				"Grandi piani di {day} su {route}? Vediamo se i pedali sono d'accordo.",
			],
			"climb": [
				"{grade}% in salita e all'improvviso il pacco pignoni sembra troppo piccolo, vero?",
				"{watts} W su un {grade}% — bella tattica, trattare con la forza di gravità.",
				"Oh no, una rampa al {grade}%! Presto, dai la colpa alla calibrazione del rullo!",
				"Salire a {watts} W sul {grade}%. La salita non sembra affatto impressionata.",
			],
			"interval": [
				"Il target è {target} W. Passa pure da quelle parti quando hai tempo.",
				"Prossimo intervallo a {target} W — inutile contrattare con il grafico.",
				"Nuovo blocco! Perfino la modalità ERG sembra scettica a {watts} W.",
				"{target} W sullo schermo. Fissare i numeri non li fa salire.",
			],
			"record": [
				"Aspetta — un nuovo {record} a {watts} W?! Controlla che il sensore non impazzisca!",
				"Va bene, nuovo {record}. Anche un orologio rotto tocca {watts} W prima o poi.",
				"Ma davvero un {record}? Ora però non montarti la testa.",
				"Un nuovo {record} su {route}! Lo ammetto, è stato fastidiosamente dignitoso.",
			],
			"overtaking": [
				"Complimenti, hai superato uno in gita al bar. Vuoi anche la banda?",
				"Guarda che sorpasso su {route} — scelto proprio mentre smettevano di pedalare.",
				"Wow, un sorpasso! Non festeggiare così tanto da perdere la prossima curva.",
				"Finalmente un sorpasso! Ci è voluta solo metà {route} per trovare il coraggio.",
			],
			"drinking": [
				"Ah sì, la pausa borraccia tattica — scusa classica per non guardare i watt.",
				"Già a bere? Il braccio oggi ha più cadenza della guarnitura.",
				"Ti idrati come nel deserto, ma stai pedalando in salotto.",
				"Bel sorso! Almeno la tecnica di gomito è da fuoriclasse.",
			],
			"secret": [
				"Turismo a caccia di {secret}? Bello sapere che hai attenzione d'avanzo.",
				"Hai trovato {secret}! Quasi compensa l'andatura da gita su {route}.",
				"Distratto da {secret} — onestamente rispetto la dedizione alle missioni extra.",
				"Avvistato {secret}! La prossima volta avvista anche un rapporto più duro.",
			],
			"easing_off": [
				"Pausa respiro? Giusto — anche il rullo aveva bisogno di un pisolino.",
				"Alleggerisci i pedali, vedo. Tranquillo, il divano non scappa mica.",
				"Ah, modalità giro panoramico. Scelta furba — non danno premi per soffrire.",
				"Un minuto in scioltezza. Dai, chiamalo «recupero attivo» — lo fanno tutti.",
			],
			"steady": [
				"{watts} W su {route}. Non sfondi il muro del suono, ma almeno la ruota gira.",
				"Uscita n. {rides} a {watts} W — emozionante quasi quanto la vernice che asciuga.",
				"{watts} W costanti di {day}. Il mio tostapane consuma di più, ma continua pure.",
				"Ancora lì a macinare su {route}. Sorprendentemente testardo per un giro di {day}.",
			],
		},
		"es": {
			"start": [
				"Mira, la bici se ha acordado de que existes un {day}. A ver cuánto dura {route}.",
				"¡Salida n.º {rides}! ¿Aún no has descubierto que {route} es más fácil con motor?",
				"Por fin con las calas enganchadas en {route}. El volante de inercia ya cogía polvo.",
				"¿Grandes planes este {day} en {route}? A ver si los pedales opinan igual.",
			],
			"climb": [
				"{grade}% cuesta arriba y de pronto el casete se queda pequeño, ¿no?",
				"{watts} W en un {grade}% — valiente táctica eso de negociar con la gravedad.",
				"¡Oh no, rampa del {grade}%! ¡Rápido, échale la culpa a la calibración!",
				"Subiendo a {watts} W en un {grade}%. La cuesta sigue sin impresionarse.",
			],
			"interval": [
				"El objetivo es {target} W. Pásate por ese barrio cuando te venga bien.",
				"Siguiente intervalo a {target} W — no intentes regatear con la gráfica.",
				"¡Nuevo bloque! Hasta el modo ERG mira con dudas esos {watts} W.",
				"{target} W en pantalla. Mirar los números fijamente no los hace subir.",
			],
			"record": [
				"Espera — ¡¿nuevo {record} con {watts} W?! ¡Revisa que el potenciómetro no falle!",
				"Vale, nuevo {record}. Hasta un reloj parado da {watts} W alguna vez.",
				"¿De verdad has marcado un {record}? Que tampoco se te suba a la cabeza.",
				"¡Un nuevo {record} en {route}! Lo admito, eso ha estado irritantemente bien.",
			],
			"overtaking": [
				"Felicidades, has pasado a alguien en paseo de café. ¿Quieres un desfile?",
				"Mírate adelantando en {route} — justo cuando han dejado de dar pedales.",
				"¡Vaya, un adelantamiento! No lo celebres tanto que te saltes la curva.",
				"¡Por fin adelantas! Solo te ha costado media {route} reunir el valor.",
			],
			"drinking": [
				"Ah sí, la pausa táctica de agua — clásica excusa para no mirar los vatios.",
				"¿Ya bebiendo? El brazo lleva más cadencia que las bielas.",
				"Hidratándote como cruzando el desierto, pero rodando en casa.",
				"¡Buen trago! Al menos tu técnica de brazo es de clase mundial.",
			],
			"secret": [
				"¿Haciendo turismo por {secret}? Se ve que te sobra atención.",
				"¡Has encontrado {secret}! Casi compensa ir a paso de turista en {route}.",
				"Distraído con {secret} — respeto tu entrega a las misiones secundarias.",
				"¡Has visto {secret}! La próxima vez intenta ver también un plato más grande.",
			],
			"easing_off": [
				"¿Un respiro? Me parece justo — hasta el rodillo necesitaba una siesta.",
				"Aflojando pedales, veo. Tranquilo, el sofá tampoco se va a ningún lado.",
				"Ah, modo paseo panorámico. Jugada inteligente — no dan premios por sufrir.",
				"Soltando un minuto. Venga, llámalo «recuperación activa» — todos lo hacen.",
			],
			"steady": [
				"{watts} W en {route}. No rompes la barrera del sonido, pero la rueda gira.",
				"Salida n.º {rides} a {watts} W — casi tan emocionante como ver secar pintura.",
				"{watts} W constantes un {day}. Mi tostadora tira más, pero tú sigue.",
				"Sigues sumando en {route}. Sorprendentemente terco para un {day}.",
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
	var l := (override_lang if override_lang != "" else TranslationServer.get_locale()).to_lower()
	for code: String in SUPPORTED_LANGS:
		if l.begins_with(code):
			return code
	return "en"


static func weekday_name(lang: String, weekday_idx := -1) -> String:
	var idx := weekday_idx if weekday_idx >= 0 else int(Time.get_datetime_dict_from_system().get("weekday", 2))
	var names: Array = WEEKDAYS.get(lang, WEEKDAYS_EN)
	return str(names[clampi(idx, 0, names.size() - 1)])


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
	var record := str(ctx.get("record_label", DEFAULT_RECORD_LABELS.get(lang, DEFAULT_RECORD_LABELS["en"])))
	var rides := str(maxi(1, int(ctx.get("rides_total", 1))))
	var secret := str(ctx.get("secret_name", DEFAULT_SECRET_NAMES.get(lang, DEFAULT_SECRET_NAMES["en"])))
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
			match lang:
				"de":
					review = "Was für ein Finale auf %s: %d Minuten, %.1f km und starke %d W im Schnitt (%d Hm)!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += " Und gleich %d neue Bestleistung%s für die Geschichtsbücher!" % [recs, "en" if recs > 1 else ""]
					suggestion = "Nächste Etappe: Nach diesem Kraftakt erst mal eine lockere Flachetappe zum Ausschütteln." if hard else ("Nächste Etappe: Morgen eine längere Bergankunft — das Publikum will eine Zugabe!" if short else "Nächste Etappe: Ein kurzes Intervall-Feuerwerk oder eine neue Bergwertung.")
				"fr":
					review = "Quelle étape sur %s : %d minutes, %.1f km et %d W de moyenne (%d m D+) !" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += (" Et %d nouveaux records personnels pour les livres d'histoire !" % recs) if recs > 1 else " Et 1 nouveau record personnel pour les livres d'histoire !"
					suggestion = "Prochaine étape : une sortie plate tranquille pour laisser les jambes récupérer après ce feu d'artifice." if hard else ("Prochaine étape : une arrivée au sommet plus longue — le public réclame un rappel !" if short else "Prochaine étape : une montée nerveuse ou un bloc d'intervalles bien rythmé.")
				"it":
					review = "Che tappa su %s: %d minuti, %.1f km e %d W di media (%d m di dislivello)!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += (" E ben %d nuovi record personali per i libri di storia!" % recs) if recs > 1 else " E 1 nuovo record personale per i libri di storia!"
					suggestion = "Prossima tappa: un giro pianeggiante in agilità per recuperare dopo questi fuochi d'artificio." if hard else ("Prossima tappa: un arrivo in salita più lungo — il pubblico vuole il bis!" if short else "Prossima tappa: una salita decisa o un blocco di intervalli ben tirato.")
				"es":
					review = "¡Qué etapa en %s: %d minutos, %.1f km y %d W de media (%d m de desnivel)!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += (" ¡Y %d nuevos récords personales para los libros de historia!" % recs) if recs > 1 else " ¡Y 1 nuevo récord personal para los libros de historia!"
					suggestion = "Próxima etapa: un rodaje llano y suave para soltar piernas tras estos fuegos artificiales." if hard else ("Próxima etapa: una llegada en alto más larga — ¡el público pide un bis!" if short else "Próxima etapa: un puerto exigente o un bloque de intervalos bien afilado.")
				_:
					review = "What a stage on %s: %d minutes, %.1f km, and %d W average (%d m climbed)!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += " Plus %d brand-new personal record%s for the history books!" % [recs, "s" if recs > 1 else ""]
					suggestion = "Next stage idea: a relaxed flat spin to let the legs recover from those fireworks." if hard else ("Next stage idea: come back for a longer summit finish — the crowd wants an encore!" if short else "Next stage idea: try a punchy climb or a crisp interval block next time.")
		FRIENDLY:
			match lang:
				"de":
					review = "Schöne Runde auf %s! %d Minuten, %.1f km und %d W im Schnitt — richtig gut gemacht." % [route, mins, km, avg_w]
					if recs > 0:
						review += " Und sogar %d neue Bestmarke%s dabei!" % [recs, "n" if recs > 1 else ""]
					suggestion = "Tipp fürs nächste Mal: Eine entspannte, flache Genussrunde zum Erholen." if hard else "Tipp fürs nächste Mal: Probier doch mal eine neue Strecke oder ein paar sanfte Hügel."
				"fr":
					review = "Belle sortie sur %s ! %d minutes, %.1f km et %d W de moyenne — bien joué." % [route, mins, km, avg_w]
					if recs > 0:
						review += (" Tu as même décroché %d nouveaux records personnels en chemin !" % recs) if recs > 1 else " Tu as même décroché 1 nouveau record personnel en chemin !"
					suggestion = "Idée pour la suite : une balade plate toute douce pour te rafraîchir les jambes." if hard else "Idée pour la suite : explore un autre parcours ou ajoute quelques douces collines."
				"it":
					review = "Bel giro su %s! %d minuti, %.1f km e %d W di media — davvero ben fatto." % [route, mins, km, avg_w]
					if recs > 0:
						review += (" Hai perfino centrato %d nuovi record personali lungo la strada!" % recs) if recs > 1 else " Hai perfino centrato 1 nuovo record personale lungo la strada!"
					suggestion = "Idea per la prossima volta: un giro facile e pianeggiante per recuperare." if hard else "Idea per la prossima volta: esplora un percorso diverso o aggiungi qualche salita dolce."
				"es":
					review = "¡Qué buena salida en %s! %d minutos, %.1f km y %d W de media — muy bien hecho." % [route, mins, km, avg_w]
					if recs > 0:
						review += (" ¡Incluso has logrado %d nuevos récords personales por el camino!" % recs) if recs > 1 else " ¡Incluso has logrado 1 nuevo récord personal por el camino!"
					suggestion = "Idea para la próxima: un paseo llano y ligero para soltar piernas." if hard else "Idea para la próxima: explora otra ruta o añade alguna subida suave."
				_:
					review = "Lovely ride on %s! %d minutes, %.1f km at %d W average — nicely done." % [route, mins, km, avg_w]
					if recs > 0:
						review += " Even grabbed %d new personal best%s along the way!" % [recs, "s" if recs > 1 else ""]
					suggestion = "Next ride idea: keep it light with an easy flat cruise to freshen up." if hard else "Next ride idea: explore a different route or add a gentle climb next time."
		ENCOURAGING:
			match lang:
				"de":
					review = "Starke Einheit auf %s: %d Min, %.1f km, %d W Schnitt und %d Hm — solide Arbeit!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += " %d neue Bestleistung%s bestätigen deinen Fortschritt." % [recs, "en" if recs > 1 else ""]
					suggestion = "Nächste Einheit: Plane eine lockere Regenerationsfahrt ein, damit der Reiz wirkt." if hard else ("Nächste Einheit: Verlängere beim nächsten Mal um 15 Minuten ruhige Grundlage." if short else "Nächste Einheit: Bau ein strukturiertes Intervall-Workout oder einen Anstieg ein.")
				"fr":
					review = "Séance solide sur %s : %d min, %.1f km, %d W de moyenne et %d m D+ — beau travail !" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += (" %d nouveaux records personnels confirment ta progression." % recs) if recs > 1 else " 1 nouveau record personnel confirme ta progression."
					suggestion = "Prochaine séance : prévois une sortie de récupération facile pour assimiler l'effort." if hard else ("Prochaine séance : ajoute 15 minutes d'endurance régulière la prochaine fois." if short else "Prochaine séance : passe à une séance d'intervalles structurée ou une longue montée.")
				"it":
					review = "Sessione solida su %s: %d min, %.1f km, %d W di media e %d m di dislivello — gran lavoro!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += (" %d nuovi record personali confermano i tuoi progressi." % recs) if recs > 1 else " 1 nuovo record personale conferma i tuoi progressi."
					suggestion = "Prossima sessione: programma un'uscita di recupero agile per assorbire questo lavoro." if hard else ("Prossima sessione: allunga di 15 minuti di fondo costante la prossima volta." if short else "Prossima sessione: inserisci un allenamento a intervalli strutturato o una salita sostenuta.")
				"es":
					review = "Sesión sólida en %s: %d min, %.1f km, %d W de media y %d m de desnivel — ¡gran trabajo!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += (" %d nuevos récords personales demuestran tu progreso." % recs) if recs > 1 else " 1 nuevo récord personal demuestra tu progreso."
					suggestion = "Próxima sesión: programa un rodaje suave de recuperación para asimilar el esfuerzo." if hard else ("Próxima sesión: añade 15 minutos de resistencia constante la próxima vez." if short else "Próxima sesión: da el paso a una sesión de intervalos estructurada o un puerto sostenido.")
				_:
					review = "Solid session on %s: %d min, %.1f km, %d W average, and %d m climbed — strong work!" % [route, mins, km, avg_w, climbed]
					if recs > 0:
						review += " %d new personal best%s prove your training is moving forward." % [recs, "s" if recs > 1 else ""]
					suggestion = "Next session: schedule an easy recovery spin so your legs absorb this work." if hard else ("Next session: stretch it out by 15 minutes of steady endurance next time." if short else "Next session: step up with a structured interval workout or a sustained climb.")
		INSULTING:
			match lang:
				"de":
					review = "%d Minuten, %.1f km und %d W Schnitt auf %s. Nicht weltbewegend, aber immerhin warst du nicht auf dem Sofa." % [mins, km, avg_w, route]
					if recs > 0:
						review += " Und %d neue Bestmarke%s — okay, ich bin ganz minimal beeindruckt." % [recs, "n" if recs > 1 else ""]
					suggestion = "Nächstes Mal: Ausnahmsweise locker ausrollen, damit du nicht wieder über den Berg jammerst." if hard else "Nächstes Mal: Such dir eine steilere Strecke, die Kassette soll auch mal arbeiten."
				"fr":
					review = "%d minutes, %.1f km et %d W de moyenne sur %s. Pas de quoi défier la physique, mais tu as battu le canapé." % [mins, km, avg_w, route]
					if recs > 0:
						review += (" Et %d nouveaux records — bon, je suis très légèrement impressionné." % recs) if recs > 1 else " Et 1 nouveau record — bon, je suis très légèrement impressionné."
					suggestion = "Prochaine sortie : tourne les jambes cool, histoire de ne pas mettre ça sur le compte de la fatigue la prochaine fois." if hard else "Prochaine sortie : choisis un parcours plus vallonné, ta cassette s'ennuie."
				"it":
					review = "%d minuti, %.1f km e %d W di media su %s. Nessuna legge fisica infranta, ma almeno hai battuto il divano." % [mins, km, avg_w, route]
					if recs > 0:
						review += (" E %d nuovi record — ok, sono vagamente impressionato." % recs) if recs > 1 else " E 1 nuovo record — ok, sono vagamente impressionato."
					suggestion = "Prossimo giro: pedala facile, così la prossima volta non dai la colpa alle gambe stanche." if hard else "Prossimo giro: scegli un percorso più mosso, così i pignoni grandi si ricordano di esistere."
				"es":
					review = "%d minutos, %.1f km y %d W de media en %s. No rompes las leyes de la física, pero al menos le has ganado al sofá." % [mins, km, avg_w, route]
					if recs > 0:
						review += (" Y %d nuevos récords — vale, estoy ligeramente impresionado." % recs) if recs > 1 else " Y 1 nuevo récord — vale, estoy ligeramente impresionado."
					suggestion = "Próxima salida: rueda suave para que no puedas culpar a las piernas cansadas." if hard else "Próxima salida: elige una ruta más dura para que tus piñones grandes recuerden que existen."
				_:
					review = "%d minutes, %.1f km, and %d W average on %s. Not breaking any physics laws, but at least you beat the sofa." % [mins, km, avg_w, route]
					if recs > 0:
						review += " And %d new record%s — fine, I'm mildly impressed." % [recs, "s" if recs > 1 else ""]
					suggestion = "Next ride: take an easy spin so you can't blame tired legs next time." if hard else "Next ride: pick a hillier route so your smaller gears remember they exist."
	return {character = ch, review = review, suggestion = suggestion, from_ai = false}
