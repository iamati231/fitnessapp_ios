#!/usr/bin/env python3
"""
Unabhaengiges Review PR #309, Phase-2-Spezifikation (Issue #308), "Verbleibende
Anforderungen": vollstaendige Schritt-fuer-Schritt-Ausfuehrungsanleitungen
(DE/EN/TR) fuer die 16 neuen Cable-/Band-Uebungen aus Phase 2 Teil 2.

build_exercise_instructions.py kann diese Eintraege nicht erzeugen - die
Uebungen existieren nicht im externen exercises-Cache, den das Skript
voraussetzt. Deshalb Direkt-Injektion hier, mit demselben normalize()
wie im Original-Skript (name-Feld bleibt deutsch, siehe Praezedenzfall
"Kabel Seitheben"/"Kabelrudern sitzend", die trotz deutschem Namen bereits
Eintraege haben).
"""
from __future__ import annotations
import json
import unicodedata
from pathlib import Path

OUT_JSON = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqCore" / "Resources" / "exercise_instructions.json"


def normalize(name: str) -> str:
    working = name.replace("ß", "ss")
    working = "".join(
        c for c in unicodedata.normalize("NFD", working)
        if unicodedata.category(c) != "Mn"
    )
    working = working.lower()
    filtered = "".join(
        c if c.isascii() and (c.isalpha() or c.isdigit()) else " "
        for c in working
    )
    return " ".join(filtered.split())


ENTRIES: dict[str, dict[str, list[str]]] = {
    "Kabel-Kniebeuge (Gegengewicht)": {
        "de": [
            "Stelle die Kabelrolle auf die unterste Position und befestige einen Griff.",
            "Halte den Griff mit beiden Händen vor der Brust und stehe hüftbreit vor dem Gerät.",
            "Gehe in die Kniebeuge, während der Griff als Gegengewicht den Oberkörper aufrecht hält.",
            "Drücke dich kontrolliert zurück in den Stand.",
        ],
        "en": [
            "Set the cable pulley to the lowest position and attach a single handle.",
            "Stand facing the machine with your feet hip-width apart and hold the handle with both hands at chest height.",
            "Keeping your chest up, bend your knees and hips to lower into a squat, letting the cable tension counterbalance your torso.",
            "Pause briefly at the bottom, then drive through your heels to stand back up.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Kablo makarasını en alt konuma ayarlayın ve tek bir tutamaç takın.",
            "Ayaklarınız kalça genişliğinde açık olacak şekilde makineye dönük durun ve tutamacı iki elinizle göğüs hizasında tutun.",
            "Göğsünüzü dik tutarak dizlerinizi ve kalçalarınızı bükün, kablo gerginliğinin üst vücudunuzu dengelemesine izin verin.",
            "Alt noktada kısa bir süre durun, ardından topuklarınızla iterek ayağa kalkın.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Kabel Ausfallschritt rückwärts": {
        "de": [
            "Befestige einen Griff auf Brusthöhe und halte ihn mit beiden Händen.",
            "Stehe aufrecht vor dem Gerät, Füße hüftbreit.",
            "Mache einen großen Schritt rückwärts und senke das hintere Knie Richtung Boden.",
            "Drücke dich über das vordere Bein zurück in den Stand.",
        ],
        "en": [
            "Attach a handle at chest height and hold it with both hands, standing tall facing the machine.",
            "Step back with one leg into a lunge position, lowering your back knee toward the floor.",
            "Keep your front knee tracking over your toes and your torso upright.",
            "Push through your front heel to return to standing.",
            "Complete all reps on one side before switching legs.",
        ],
        "tr": [
            "Göğüs hizasına bir tutamaç takın ve iki elinizle tutarak makineye dönük dik durun.",
            "Bir bacağınızla geriye doğru büyük bir adım atarak hamle pozisyonuna geçin, arka dizinizi yere doğru indirin.",
            "Ön dizinizin ayak uçlarınızla aynı hizada kalmasına ve gövdenizin dik durmasına dikkat edin.",
            "Ayağa kalkmak için ön topuğunuzla itin.",
            "Bir taraftaki tüm tekrarları tamamladıktan sonra bacak değiştirin.",
        ],
    },
    "Kabel Beinbeuge stehend": {
        "de": [
            "Befestige eine Fußschlaufe am unteren Kabelzug und lege sie um den Knöchel.",
            "Stehe aufrecht und halte dich am Gerät fest.",
            "Beuge das Knie und ziehe die Ferse Richtung Gesäß.",
            "Senke das Bein kontrolliert zurück in die Ausgangsposition.",
        ],
        "en": [
            "Attach an ankle strap to the low pulley and secure it around one ankle.",
            "Stand facing the machine and hold on to it for balance.",
            "Keeping your standing leg slightly bent, curl your working heel up toward your glutes.",
            "Pause briefly at the top, then lower the leg back down with control.",
            "Complete all reps on one side before switching legs.",
        ],
        "tr": [
            "Alçak makaraya bir ayak bileği kayışı takın ve bir ayak bileğinize sabitleyin.",
            "Makineye dönük durun ve denge için makineye tutunun.",
            "Destek bacağınızı hafif bükük tutarak, çalışan bacağınızın topuğunu kalçanıza doğru kıvırın.",
            "Üst noktada kısa bir süre durun, ardından bacağı kontrollü şekilde indirin.",
            "Bir taraftaki tüm tekrarları tamamladıktan sonra bacak değiştirin.",
        ],
    },
    "Kabel Rumänisches Kreuzheben": {
        "de": [
            "Befestige eine gerade Stange oder einen Griff am unteren Kabelzug.",
            "Stehe aufrecht, Füße hüftbreit, und halte die Stange vor dem Körper.",
            "Beuge dich mit geradem Rücken an der Hüfte nach vorne, Knie bleiben leicht gebeugt.",
            "Richte dich auf, indem du die Hüfte nach vorne streckst.",
        ],
        "en": [
            "Attach a straight bar or handle to the low pulley and stand facing away from the machine.",
            "Hold the bar in front of your thighs with your feet hip-width apart and knees slightly bent.",
            "Keeping your back straight, hinge forward at the hips, lowering the bar along your legs.",
            "Feel a stretch in your hamstrings, then drive your hips forward to return to standing.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Alçak makaraya düz bir bar veya tutamaç takın ve makineden uzağa dönük durun.",
            "Ayaklarınız kalça genişliğinde açık ve dizleriniz hafif bükülü olacak şekilde barı uyluklarınızın önünde tutun.",
            "Sırtınızı düz tutarak kalçalarınızdan öne doğru eğilin, barı bacaklarınız boyunca indirin.",
            "Hamstringlerinizde bir gerilme hissedin, ardından ayağa kalkmak için kalçalarınızı öne itin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Kabel Wadenheben stehend": {
        "de": [
            "Befestige einen Griff am unteren Kabelzug und stelle die Fußballen auf eine erhöhte Kante.",
            "Halte den Griff zur Stabilisierung und lass die Fersen absinken.",
            "Drücke dich auf die Zehenspitzen.",
            "Senke die Fersen kontrolliert wieder ab.",
        ],
        "en": [
            "Attach a handle to the low pulley and stand with the balls of your feet on a raised platform, holding the handle for balance.",
            "Let your heels drop below the platform edge to feel a stretch in your calves.",
            "Press through the balls of your feet to raise your heels as high as possible.",
            "Pause at the top, then lower your heels back down with control.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Alçak makaraya bir tutamaç takın ve ayak parmaklarınızın ucunu yükseltilmiş bir platforma yerleştirerek denge için tutamacı tutun.",
            "Baldırlarınızda bir gerilme hissetmek için topuklarınızın platform kenarının altına inmesine izin verin.",
            "Topuklarınızı olabildiğince yükseğe kaldırmak için ayak parmaklarınızın ucuyla itin.",
            "Üst noktada durun, ardından topuklarınızı kontrollü şekilde indirin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Kabel Wadenheben einbeinig": {
        "de": [
            "Befestige einen Griff am unteren Kabelzug und stelle dich mit einem Fußballen auf eine erhöhte Kante.",
            "Hebe den anderen Fuß vom Boden und halte dich am Griff fest.",
            "Drücke dich auf die Zehenspitzen des Standbeins.",
            "Senke die Ferse kontrolliert unter die Kante ab.",
        ],
        "en": [
            "Attach a handle to the low pulley and stand on the ball of one foot on a raised platform, holding the handle for balance.",
            "Lift your other foot off the ground behind you.",
            "Press through the ball of your standing foot to raise your heel as high as possible.",
            "Lower your heel back down below the platform edge with control.",
            "Complete all reps on one side before switching legs.",
        ],
        "tr": [
            "Alçak makaraya bir tutamaç takın ve denge için tutamacı tutarak bir ayağınızın ucuyla yükseltilmiş bir platformda durun.",
            "Diğer ayağınızı arkanızda yerden kaldırın.",
            "Topuğunuzu olabildiğince yükseğe kaldırmak için destek ayağınızın ucuyla itin.",
            "Topuğunuzu kontrollü şekilde platform kenarının altına indirin.",
            "Bir taraftaki tüm tekrarları tamamladıktan sonra bacak değiştirin.",
        ],
    },
    "Band Liegestütz": {
        "de": [
            "Lege das Band um den oberen Rücken und halte die Enden unter den Händen am Boden fest.",
            "Gehe in die Liegestützposition, Hände unter den Schultern.",
            "Beuge die Ellbogen und senke die Brust Richtung Boden.",
            "Drücke dich gegen den Widerstand des Bandes zurück nach oben.",
        ],
        "en": [
            "Loop a resistance band across your upper back and hold one end under each hand on the floor.",
            "Get into a push-up position with your hands under your shoulders and your body in a straight line.",
            "Bend your elbows and lower your chest toward the floor.",
            "Press back up against the band's resistance to the starting position.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Bir direnç bandını üst sırtınızın etrafına dolayın ve her bir ucunu yerdeki ellerinizin altında tutun.",
            "Ellerinizi omuzlarınızın altına koyarak ve vücudunuzu düz bir çizgide tutarak şınav pozisyonuna geçin.",
            "Dirseklerinizi bükün ve göğsünüzü yere doğru indirin.",
            "Bandın direncine karşı başlangıç pozisyonuna geri itin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Band Chest Press stehend": {
        "de": [
            "Befestige das Band hinter dir auf Brusthöhe.",
            "Stehe aufrecht, einen Fuß leicht vorgestellt, und halte je ein Ende in jeder Hand.",
            "Drücke die Hände nach vorne, bis die Arme gestreckt sind.",
            "Führe die Hände kontrolliert zurück zur Brust.",
        ],
        "en": [
            "Anchor the band behind you at chest height.",
            "Stand facing away from the anchor with one foot staggered forward, holding one end in each hand at chest level.",
            "Press your hands forward until your arms are fully extended.",
            "Slowly return your hands back to chest level, keeping tension on the band.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Bandı arkanıza göğüs hizasında sabitleyin.",
            "Bağlantı noktasından uzağa dönük, bir ayağınız önde olacak şekilde durun ve her elinizde bir ucu göğüs hizasında tutun.",
            "Kollarınız tamamen uzayana kadar ellerinizi öne doğru itin.",
            "Bantta gerginliği koruyarak ellerinizi yavaşça göğüs hizasına geri getirin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Band Seitheben": {
        "de": [
            "Stelle dich mit beiden Füßen auf die Mitte des Bandes.",
            "Halte je ein Ende in jeder Hand neben dem Körper.",
            "Hebe die Arme seitlich bis auf Schulterhöhe.",
            "Senke die Arme kontrolliert wieder ab.",
        ],
        "en": [
            "Stand on the middle of the band with both feet, holding one end in each hand by your sides.",
            "Keeping a slight bend in your elbows, raise your arms out to the sides until they reach shoulder height.",
            "Pause briefly at the top.",
            "Lower your arms back down with control.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Her iki ayağınızla bandın ortasına basarak durun, her elinizde bir ucu yanlarınızda tutun.",
            "Dirseklerinizde hafif bir bükülme olacak şekilde, kollarınızı omuz hizasına gelene kadar yanlara doğru kaldırın.",
            "Üst noktada kısa bir süre durun.",
            "Kollarınızı kontrollü şekilde indirin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Band Schulterdrücken": {
        "de": [
            "Stelle dich mit beiden Füßen auf die Mitte des Bandes.",
            "Halte je ein Ende auf Schulterhöhe, Handflächen nach vorne.",
            "Drücke die Hände nach oben, bis die Arme gestreckt sind.",
            "Senke die Hände kontrolliert zurück auf Schulterhöhe.",
        ],
        "en": [
            "Stand on the middle of the band with both feet, holding one end in each hand at shoulder height, palms facing forward.",
            "Press your hands straight up overhead until your arms are fully extended.",
            "Pause briefly at the top.",
            "Lower your hands back down to shoulder height with control.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Her iki ayağınızla bandın ortasına basarak durun, her elinizde bir ucu omuz hizasında ve avuçlarınız öne bakacak şekilde tutun.",
            "Kollarınız tamamen uzanana kadar ellerinizi doğrudan yukarı, baş üstüne doğru itin.",
            "Üst noktada kısa bir süre durun.",
            "Ellerinizi kontrollü şekilde omuz hizasına geri indirin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Band Trizepsdrücken": {
        "de": [
            "Befestige das Band über Kopfhöhe.",
            "Greife beide Enden mit den Ellbogen eng am Körper.",
            "Strecke die Arme nach unten, bis sie vollständig gestreckt sind.",
            "Führe die Hände kontrolliert zurück nach oben.",
        ],
        "en": [
            "Anchor the band above head height.",
            "Hold both ends with your elbows tucked close to your sides.",
            "Extend your forearms downward until your arms are fully straight.",
            "Slowly return your hands back up to the starting position.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Bandı baş hizasının üzerine sabitleyin.",
            "Dirsekleriniz vücudunuza yakın olacak şekilde her iki ucu tutun.",
            "Kollarınız tamamen düzleşene kadar önkollarınızı aşağı doğru uzatın.",
            "Ellerinizi yavaşça başlangıç pozisyonuna geri getirin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Band Kickback": {
        "de": [
            "Befestige das Band tief vor dir und beuge dich leicht nach vorne.",
            "Halte ein Ende mit dem Ellbogen angewinkelt neben der Hüfte.",
            "Strecke den Unterarm nach hinten, bis der Arm vollständig gestreckt ist.",
            "Beuge den Arm kontrolliert zurück in die Ausgangsposition.",
        ],
        "en": [
            "Anchor the band low in front of you and hinge slightly forward at the hips.",
            "Hold one end with your elbow bent and tucked close to your side.",
            "Keeping your upper arm still, extend your forearm backward until your arm is fully straight.",
            "Bend your arm back to the starting position with control.",
            "Complete all reps on one side before switching arms.",
        ],
        "tr": [
            "Bandı önünüze alçak bir noktaya sabitleyin ve kalçalarınızdan hafifçe öne eğilin.",
            "Bir ucu dirseğiniz bükülü ve vücudunuza yakın olacak şekilde tutun.",
            "Üst kolunuzu sabit tutarak, önkolunuzu kolunuz tamamen düzleşene kadar geriye doğru uzatın.",
            "Kolunuzu kontrollü şekilde başlangıç pozisyonuna geri bükün.",
            "Bir taraftaki tüm tekrarları tamamladıktan sonra kol değiştirin.",
        ],
    },
    "Band Beinbeuge liegend": {
        "de": [
            "Befestige das Band tief an einem festen Punkt und lege das andere Ende um einen Knöchel.",
            "Lege dich mit dem Gesicht nach unten hin, das Band gespannt.",
            "Beuge das Knie und ziehe die Ferse Richtung Gesäß.",
            "Senke das Bein kontrolliert zurück in die Ausgangsposition.",
        ],
        "en": [
            "Anchor the band low to a fixed point and loop the other end around one ankle.",
            "Lie face down with the band under tension, legs extended.",
            "Keeping your hips on the floor, curl your heel up toward your glutes.",
            "Lower your leg back down with control.",
            "Complete all reps on one side before switching legs.",
        ],
        "tr": [
            "Bandı alçak sabit bir noktaya bağlayın ve diğer ucunu bir ayak bileğinize dolayın.",
            "Bant gergin halde, bacaklarınız uzatılmış şekilde yüzüstü yatın.",
            "Kalçalarınızı yerde tutarak, topuğunuzu kalçanıza doğru kıvırın.",
            "Bacağınızı kontrollü şekilde başlangıç pozisyonuna indirin.",
            "Bir taraftaki tüm tekrarları tamamladıktan sonra bacak değiştirin.",
        ],
    },
    "Band Rumänisches Kreuzheben": {
        "de": [
            "Stelle dich mit beiden Füßen auf die Mitte des Bandes.",
            "Halte je ein Ende vor den Oberschenkeln, Knie leicht gebeugt.",
            "Beuge dich mit geradem Rücken an der Hüfte nach vorne.",
            "Richte dich auf, indem du die Hüfte nach vorne streckst.",
        ],
        "en": [
            "Stand on the middle of the band with both feet, holding one end in each hand in front of your thighs.",
            "Keeping your knees slightly bent and back straight, hinge forward at the hips, lowering the band along your legs.",
            "Feel a stretch in your hamstrings at the bottom.",
            "Drive your hips forward to return to standing.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Her iki ayağınızla bandın ortasına basarak durun, her elinizde bir ucu uyluklarınızın önünde tutun.",
            "Dizlerinizi hafif bükülü ve sırtınızı düz tutarak, kalçalarınızdan öne eğilin, bandı bacaklarınız boyunca indirin.",
            "Alt noktada hamstringlerinizde bir gerilme hissedin.",
            "Ayağa kalkmak için kalçalarınızı öne itin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Band Wadenheben": {
        "de": [
            "Stelle dich mit den Fußballen auf das Band, Enden in den Händen.",
            "Halte die Arme gestreckt neben dem Körper.",
            "Drücke dich auf die Zehenspitzen.",
            "Senke die Fersen kontrolliert ab.",
        ],
        "en": [
            "Stand on the band with the balls of your feet, holding one end in each hand by your sides.",
            "Keep your arms straight for stability.",
            "Press through the balls of your feet to raise your heels as high as possible.",
            "Lower your heels back down with control.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Ayak parmaklarınızın ucuyla bandın üzerinde durun, her elinizde bir ucu yanlarınızda tutun.",
            "Denge için kollarınızı düz tutun.",
            "Topuklarınızı olabildiğince yükseğe kaldırmak için ayak parmaklarınızın ucuyla itin.",
            "Topuklarınızı kontrollü şekilde indirin.",
            "İstenilen sayıda tekrar için tekrarlayın.",
        ],
    },
    "Band Wadenheben einbeinig": {
        "de": [
            "Stelle dich mit dem Fußballen eines Fußes auf das Band, Ende in der Hand.",
            "Hebe den anderen Fuß vom Boden.",
            "Drücke dich auf die Zehenspitzen des Standbeins.",
            "Senke die Ferse kontrolliert ab.",
        ],
        "en": [
            "Stand on the band with the ball of one foot, holding one end in your hand.",
            "Lift your other foot off the ground behind you.",
            "Press through the ball of your standing foot to raise your heel as high as possible.",
            "Lower your heel back down with control.",
            "Complete all reps on one side before switching legs.",
        ],
        "tr": [
            "Bir ayağınızın ucuyla bandın üzerinde durun, bir ucunu elinizde tutun.",
            "Diğer ayağınızı arkanızda yerden kaldırın.",
            "Topuğunuzu olabildiğince yükseğe kaldırmak için destek ayağınızın ucuyla itin.",
            "Topuğunuzu kontrollü şekilde indirin.",
            "Bir taraftaki tüm tekrarları tamamladıktan sonra bacak değiştirin.",
        ],
    },
}


def main() -> int:
    data = json.loads(OUT_JSON.read_text(encoding="utf-8"))
    added = skipped = 0
    for display_name, steps in ENTRIES.items():
        key = normalize(display_name)
        if key in data:
            skipped += 1
            print(f"SKIP (already present): {key!r}")
            continue
        data[key] = steps
        added += 1
    OUT_JSON.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Phase 2 instructions inject: added={added}, skipped={skipped}, total={len(data)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
