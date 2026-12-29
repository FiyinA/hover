import Foundation
@testable import DiveKit

// MARK: "in the background" in the languages other than English and French
@MainActor func backgroundLanguageChecks() {
    // For each: what asks for work in the background, then what does not (a "don't", a layer, music or wallpaper, an everyday sentence).
    let spoken: [String: (asks: [String], not: [String])] = [
        "de": (
            [
                "Such im Hintergrund einen Flug nach Lissabon", "Öffne Notizen im Hintergrund, bitte", "Im Hintergrund: fasse dieses Fenster zusammen",
                "Prüfe meine Mails, während ich weiterarbeite", "Such das, waehrend ich am Bericht arbeite", "Öffne Safari, ohne meine Maus zu benutzen",
                "Mach das, ohne mir den Bildschirm wegzunehmen", "Nein, mach das im Hintergrund", "Ich finde den Beleg nicht, such ihn im Hintergrund",
                "Füge das Foto vom Strand im Hintergrund zu meinem Album hinzu", "Stell im Hintergrund ein Fotoalbum zusammen",
                "Schreib „Titel“ im Hintergrund", "Setz das Bild im Hintergrund ein, ohne meine Maus zu bewegen",
                "Mach Musik an und such im Hintergrund einen Flug",
                "Ich möchte, dass du das im Hintergrund machst", "Schau im Hintergrund, ob der Laden nicht zu hat",
            ],
            [
                "Mach das nicht im Hintergrund", "Such das bitte nicht im Hintergrund", "Setz das Bild in den Hintergrund",
                "Füge ein Foto vom Strand im Hintergrund ein",
                "Kannst du das Logo im Hintergrund platzieren?", "Spiel etwas Jazz im Hintergrund", "Lass Musik im Hintergrund laufen",
                "Nimm das Foto als Hintergrundbild",
                "Mach den Hintergrund blau", "Mein Hintergrund ist Physik", "Was läuft gerade im Hintergrund?", "Was ist im Hintergrund dieses Bildes?",
                "Tippe „im Hintergrund“", "Schreib im Hintergrund", "Kauf eine Tastatur ohne Maus", "Such Hintergrundinformationen zum Streik",
                "Wie starte ich ein Skript im Hintergrund?", "Ich arbeite morgen bis fünf", "Ich möchte nicht, dass du das im Hintergrund machst",
                "Öffne nicht Safari, Mail oder Notizen im Hintergrund",
            ]
        ),
        "es": (
            [
                "Busca en segundo plano un vuelo a Lisboa", "En segundo plano, resume esta ventana", "Hazlo en el fondo, por favor",
                "Revisa mi correo mientras trabajo",
                "Busca un hotel mientras sigo trabajando", "Abre Notas sin usar mi ratón", "Abre Notas sin mover el raton", "Hazlo sin ocupar mi pantalla",
                "No, hazlo en segundo plano", "No encuentro el recibo, búscalo en segundo plano", "Añade la foto a mi álbum en segundo plano",
                "En background, abre Safari",
                "Pon la cita del martes en mi calendario en segundo plano", "Pon la foto en segundo plano sin usar mi ratón", "Escribe «Hola» en segundo plano",
            ],
            [
                "No lo hagas en segundo plano", "Nunca abras Safari en segundo plano", "Pon la foto de la playa en segundo plano",
                "¿Puedes poner el logo en segundo plano?",
                "Pon música de fondo", "Reproduce jazz en segundo plano", "Pon esta foto de fondo de pantalla", "Pon el fondo azul",
                "En el fondo, creo que tienes razón",
                "Mi plan para el fondo de pensiones", "¿Qué se está ejecutando en segundo plano?", "¿Qué hay en segundo plano de la foto?",
                "Escribe «en segundo plano»",
                "No lo hagas en background", "¿Cómo copio un texto sin usar el ratón?", "Quiero un plano del segundo piso", "Compra un ratón sin cable",
                "No quiero que lo hagas en segundo plano",
                "No abras Safari, Notas ni Mail en segundo plano",
                "Haz una lista de fondos de inversión",
            ]
        ),
        "it": (
            [
                "Cerca in background un volo per Lisbona", "In secondo piano, riassumi questa finestra", "Fallo in sottofondo, per favore",
                "Controlla la posta mentre lavoro",
                "Cerca un hotel mentre continuo a lavorare", "Apri Note senza usare il mio mouse", "Apri Note senza muovere il mouse",
                "Fallo senza occupare il mio schermo",
                "No, fallo in background", "Non trovo la ricevuta, cercala in background", "Aggiungi la foto al mio album in background",
                "Scrivi «Ciao» in background",
            ],
            [
                "Non farlo in background", "Non aprire Safari in background", "Metti la foto della spiaggia in secondo piano",
                "Puoi mettere il logo in background?",
                "Metti un po' di musica in sottofondo", "Riproduci del jazz in background", "Usa questa foto come sfondo", "Fai lo sfondo blu",
                "Il mio background è in fisica",
                "Cosa c'è in secondo piano nella foto?", "Cosa sta girando in background?", "Scrivi «in background»",
                "Come si copia un testo senza usare il mouse?",
                "L'ufficio è al secondo piano", "Mentre aspetto, metti un timer", "Mentre lui lavora, manda un messaggio",
            ]
        ),
        "pt": (
            [
                "Procura em segundo plano um voo para Lisboa", "Em segundo plano, resume esta janela", "Faça isso em plano de fundo, por favor",
                "Roda isso no fundo",
                "Verifica o meu email enquanto trabalho", "Procure um hotel enquanto eu continuo trabalhando", "Abre as Notas sem usar o meu rato",
                "Abra o Safari sem mexer no mouse",
                "Faz isso sem ocupar a minha tela", "Não, faz isso em segundo plano", "Nao acho o recibo, procura em segundo plano",
                "Adiciona a foto ao meu álbum em segundo plano",
                "Escreve «Olá» em segundo plano",
            ],
            [
                "Não faças isso em segundo plano", "Nao abra o Safari em segundo plano", "Coloca a foto da praia em segundo plano", "Podes pôr o fundo azul?",
                "Toca jazz em segundo plano", "Coloque uma música de fundo", "Usa esta foto como imagem de fundo", "Muda o fundo de tela",
                "No fundo, acho que tens razão",
                "O que está a correr em segundo plano?", "O que há em segundo plano na foto?", "Escreve «em segundo plano»",
                "Como copio um texto sem usar o mouse?",
                "O contrato ficou mais barato", "O meu plano para o segundo semestre", "Faz scroll até ao fundo da página",
            ]
        ),
        "nl": (
            [
                "Zoek op de achtergrond een vlucht naar Lissabon", "In de achtergrond, vat dit venster samen", "Open Notities op de achtergrond, alsjeblieft",
                "Check mijn mail terwijl ik werk", "Zoek een hotel terwijl ik aan het rapport werk", "Open Notities zonder mijn muis te gebruiken",
                "Doe het zonder mijn scherm over te nemen",
                "Nee, doe het op de achtergrond", "Ik kan de bon niet vinden, zoek hem op de achtergrond", "Voeg de foto toe aan mijn album op de achtergrond",
                "Schrijf “Hoi” op de achtergrond", "Draai het script op de achtergrond",
            ],
            [
                "Doe dit niet op de achtergrond", "Zet de foto van het strand op de achtergrond", "Kun je het logo op de achtergrond plaatsen?",
                "Speel wat jazz op de achtergrond",
                "Zet wat muziek op de achtergrond aan", "Gebruik deze foto als achtergrond", "Maak de achtergrond blauw", "Mijn achtergrond is natuurkunde",
                "Wat draait er op de achtergrond?", "Wat staat er op de achtergrond van de foto?", "Typ “op de achtergrond”",
                "Zoek achtergrondinformatie over de staking",
                "Ik werk morgen tot vijf uur", "Ik wil niet dat je dit op de achtergrond doet",
            ]
        ),
        "pl": (
            [
                "Znajdź w tle lot do Lizbony", "W tle podsumuj to okno", "Otwórz Notatki w tle, proszę", "Sprawdź pocztę, podczas gdy pracuję",
                "Znajdz hotel, gdy ja dalej pracuje",
                "Otwórz Notatki bez używania mojej myszki", "Zrób to, nie ruszając myszką", "Nie ruszając myszką, otwórz w tle Notatki", "Nie, zrób to w tle",
                "Nie mogę znaleźć paragonu, poszukaj go w tle", "Dodaj zdjęcie do albumu w tle", "Pobierz w tle zdjęcia z wakacji", "Napisz „Cześć” w tle",
                "Chcę, żebyś zrobił to w tle", "Włącz tryb ciemny w tle",
            ],
            [
                "Nie rób tego w tle", "Nigdy nie otwieraj Safari w tle", "Umieść zdjęcie z plaży w tle", "Wstaw niebieski prostokąt w tle", "Puść jazz w tle",
                "Włącz muzykę w tle",
                "Ustaw to zdjęcie jako tło pulpitu", "Zmień tło na niebieskie", "Mam wykształcenie z fizyki", "Co działa w tle?", "Co jest w tle tego zdjęcia?",
                "Wpisz „w tle”",
                "Sprawdź, kiedy pracuję w przyszłym tygodniu", "Kup klawiaturę bez myszki", "Nie chcę, żebyś robił to w tle",
            ]
        ),
        "sv": (
            [
                "Sök i bakgrunden efter ett flyg till Lissabon", "I bakgrunden, sammanfatta det här fönstret", "Öppna Anteckningar i bakgrunden, tack",
                "Kolla min mejl medan jag jobbar",
                "Hitta ett hotell medan jag fortsätter arbeta", "Öppna Anteckningar utan att använda min mus", "Gör det utan att röra musen",
                "Gör det utan att ta över min skarm",
                "Nej, gör det i bakgrunden", "Jag hittar inte kvittot, sök efter det i bakgrunden", "Lägg till bilden i mitt album i bakgrunden",
                "Skriv ”Hej” i bakgrunden", "Kör skriptet i bakgrunden",
                "Kolla i bakgrunden om affären är öppen eller inte",
            ],
            [
                "Gör det inte i bakgrunden", "Öppna aldrig Safari i bakgrunden", "Lägg bilden från stranden i bakgrunden",
                "Kan du placera loggan i bakgrunden?", "Spela lite jazz i bakgrunden",
                "Sätt på lite musik i bakgrunden", "Använd bilden som bakgrund", "Gör bakgrunden blå", "Min bakgrund är i fysik", "Vad körs i bakgrunden?",
                "Vad syns i bakgrunden på bilden?",
                "Skriv ”i bakgrunden”", "Jag jobbar till fem i morgon", "Hur kopierar man utan att använda musen?",
            ]
        ),
        "no": (
            [
                "Finn et fly til Lisboa i bakgrunnen", "I bakgrunnen, lag en liste i Notater", "Åpne Notater i bakgrunnen, takk",
                "Sjekk e-posten min mens jeg jobber",
                "Finn et hotell mens jeg fortsetter å arbeide", "Åpne Notater uten å bruke musa mi", "Gjør det uten å røre musen",
                "Gjor det uten a ta over skjermen min", "Nei, gjør det i bakgrunnen",
                "Jeg finner ikke kvitteringen, let etter den i bakgrunnen", "Lag ei handleliste i bakgrunnen", "Legg bildet i albumet mitt i bakgrunnen",
                "Skriv «Hei» i bakgrunnen", "Kjør skriptet i bakgrunnen",
            ],
            [
                "Ikke gjør det i bakgrunnen", "Ikkje opne Safari i bakgrunnen", "Legg bildet fra stranda i bakgrunnen", "Kan du plassere logoen i bakgrunnen?",
                "Spill litt jazz i bakgrunnen",
                "Sett på litt musikk i bakgrunnen", "Bruk bildet som bakgrunn", "Gjør bakgrunnen blå", "Jeg har bakgrunn fra fysikk",
                "Hva kjører i bakgrunnen?", "Hva er i bakgrunnen på bildet?",
                "Skriv «i bakgrunnen»", "Jeg jobber til fem i morgen",
            ]
        ),
        "fi": (
            [
                "Etsi taustalla lento Lissaboniin", "Taustalla: tee yhteenveto tästä ikkunasta", "Avaa Muistiinpanot taustalla, kiitos",
                "Tarkista sähköpostini, kun teen töitä",
                "Etsi hotelli sillä aikaa kun työskentelen", "Avaa Muistiinpanot käyttämättä hiirtäni", "Tee se hiireen koskematta",
                "Tee se kayttamatta minun hiirta", "Ei, tee se taustalla",
                "En löydä kuittia, etsi se taustalla", "Ala etsiä lentoja taustalla", "Lisää kuva albumiini taustalla", "Haluan, että teet sen taustalla",
                "Laita muistutus taustalla",
                "Kirjoita ”Hei” taustalla",
            ],
            [
                "Älä tee sitä taustalla", "Ala tee sita taustalla", "Älä avaa Safaria taustalla", "Lisää kuva taustalle", "Laita musiikkia soimaan taustalla",
                "Soita jazzia taustalla",
                "Aseta kuva taustakuvaksi", "Vaihda tausta siniseksi", "Taustani on fysiikassa", "Mitä taustalla tapahtuu?", "Mitä kuvan taustalla on?",
                "Sulje taustalla olevat ikkunat",
                "Kirjoita ”taustalla”", "Teen huomenna töitä viiteen", "En halua, että teet sen taustalla",
            ]
        ),
        "ar": (
            [
                "ابحث في الخلفية عن رحلة إلى لشبونة", "في الخلفية، لخص هذه النافذة", "افتح الملاحظات في الخلفيه من فضلك", "تحقق من بريدي بينما أعمل",
                "دور على فندق وانا شغال",
                "افتح الملاحظات بدون استخدام الماوس", "افعل ذلك دون تحريك الفأرة", "لا، افعل ذلك في الخلفية", "لا أجد الإيصال، ابحث عنه في الخلفية",
                "أضف الصورة إلى ألبومي في الخلفية",
                "اكتب «مرحبا» في الخلفية", "شغّل السكربت في الخلفية",
            ],
            [
                "لا تفعل ذلك في الخلفية", "لا تفتح سفاري في الخلفية", "ضع صورة الشاطئ في الخلفية", "شغّل موسيقى في الخلفية", "اجعل هذه الصورة خلفية الشاشة",
                "غيّر لون الخلفية إلى الأزرق",
                "خلفيتي في الفيزياء", "ما الذي يعمل في الخلفية؟", "ماذا يوجد في خلفية الصورة؟", "اكتب «في الخلفية»", "أعمل غدا حتى الخامسة",
                "افتح الكاميرا الخلفية",
            ]
        ),
        "hi": (
            [
                "बैकग्राउंड में लिस्बन की फ्लाइट ढूंढो", "नोट्स बैकग्राउंड में खोलो", "बैकग्राउण्ड में इस विंडो का सारांश बनाओ", "जब तक मैं काम कर रहा हूँ, मेरे ईमेल देखो", "मेरे काम करते समय होटल ढूंढो",
                "मेरा माउस इस्तेमाल किए बिना नोट्स खोलो", "बिना माउस हिलाए नोट्स खोलो", "नहीं, बैकग्राउंड में करो", "बैकग्राउंड में देखो कि दुकान खुली है या नहीं", "background mein flight dhundo",
                "yeh background me karo", "फ़ोटो को मेरे एल्बम में बैकग्राउंड में डालो", "क्या आप बैकग्राउंड में फ्लाइट ढूंढ सकते हैं?", "“नमस्ते” बैकग्राउंड में लिखो", "मेरी स्क्रीन इस्तेमाल किए बिना नोट्स खोलो",
            ],
            [
                "बैकग्राउंड में मत करो", "इसे बैकग्राउंड में नहीं करना", "background me mat karo", "इस फ़ोटो को बैकग्राउंड में लगाओ", "बैकग्राउंड में एक नीला आयत डालो", "बैकग्राउंड में गाना चलाओ",
                "background mein music bajao", "इस फोटो को वॉलपेपर बनाओ", "बैकग्राउंड नीला कर दो", "मेरा बैकग्राउंड फिजिक्स का है", "बैकग्राउंड में क्या चल रहा है?", "इस तस्वीर के बैकग्राउंड में क्या है?",
                "“बैकग्राउंड में” लिखो", "मैं कल पाँच बजे तक काम करूँगा", "मैं नहीं चाहता कि तुम यह बैकग्राउंड में करो",
                "माउस इस्तेमाल किए बिना कॉपी कैसे करें?",
            ]
        ),
        "ja": (
            [
                "バックグラウンドでリスボン行きの便を調べて", "メモをバックグラウンドで開いてください", "裏でこのウィンドウを要約しておいて", "作業している間にメールを確認して", "仕事を続けている間にホテルを探して", "マウスを使わずにメモを開いて",
                "バックグラウンドで調べて、マウスは使わないで", "いや、バックグラウンドでやって", "バックグラウンドで牛乳を買うようにリマインドして、忘れないでね", "画面を占有しないでやって", "「こんにちは」とバックグラウンドで書いて", "バックグラウンドで動いて",
                "バックグラウンドでパンを焼く方法を調べて",
            ],
            [
                "バックグラウンドでやらないで", "バックグラウンドではなく、ここで開いて", "この写真を背景に置いて", "写真をバックグラウンドに入れて", "バックグラウンドで音楽を流して", "この写真を壁紙にして", "背景を青にして", "私の専門は物理です",
                "バックグラウンドで何が動いているの？", "バックグラウンドで動いているアプリを教えて", "「バックグラウンドで」と入力して", "明日は五時まで仕事です", "マウスを使わずにコピーする方法を教えて", "バックグラウンドでの更新をオフにして", "建物の裏で撮った写真を探して",
            ]
        ),
        "ko": (
            [
                "백그라운드에서 리스본행 항공편을 찾아줘", "메모를 백그라운드에서 열어줘", "백그라운드로 실행해 줘", "내가 일하는 동안 메일 확인해 줘", "계속 작업하는 동안 호텔 찾아줘", "마우스를 쓰지 않고 메모 열어줘", "내 화면을 차지하지 말고 해줘",
                "아니, 백그라운드에서 해줘", "백그라운드에서 잊지 말고 우유 사기 알림 추가해 줘", "백그라운드에서 뭐 좀 찾아줘", "“안녕”이라고 백그라운드에서 써줘", "뒤에서 조용히 처리해 줘",
            ],
            [
                "백그라운드에서 하지 마", "백그라운드에서 실행하지 말아 줘", "백그라운드 말고 여기서 열어줘", "이 사진을 배경에 넣어줘", "이 사진을 백그라운드로 설정해줘", "백그라운드에서 음악 틀어줘", "이 사진을 배경화면으로 해줘",
                "배경을 파란색으로 바꿔줘",
                "제 전공은 물리학이에요", "백그라운드에서 뭐가 돌아가고 있어?", "“백그라운드에서”라고 입력해 줘", "내일 다섯 시까지 일해", "마우스를 쓰지 않고 복사하는 방법 알려줘", "뒤에서 두 번째 사진 열어줘",
            ]
        ),
    ]
    let expected = Set(SpokenLanguage.all.map(\.code)).subtracting(["en", "fr"])
    check(Set(spoken.keys) == expected, "every language Hover hears, beside English and French")
    for (code, phrases) in spoken.sorted(by: { $0.key < $1.key }) {
        for words in phrases.asks { check(BackgroundRequest(words)?.text == words, "\(code), work in the background: \(words)") }
        // "In background" and "en background" are English and French too: Windows tells the language of a few words less well.
        for words in phrases.not where !onWindows || !["in background", "en background"].contains(where: words.contains) {
            check(BackgroundRequest(words) == nil, "\(code), no work in the background: \(words)")
        }
    }

    // Elsewhere than on the Mac, the request is heard to say that it cannot be done there.
    check(BackgroundRequest.isAvailable != onWindows && !(onWindows && Preferences.background), "background work is for the Mac")
    check(BackgroundRequest("In the background, open Notes")?.macOnly.hasPrefix("Working in the background is only on the Mac") == true, "said in English")
    check(BackgroundRequest("Ouvre Notes en arrière-plan et lis ma liste")?.macOnly.hasPrefix("Le travail en arrière-plan") == true, "said in French")

    // English and French sentences with the words of another language in them.
    for words in ["Run the non-urgent updates in background", "Ouvre Safari en background", "In the background, look up the hotel Fondo Plano"] {
        check(BackgroundRequest(words) != nil, "still asks: \(words)")
    }
    for words in ["N'ouvre pas Safari en background", "Put this picture in background", "Send the photo without the background me and Paul"] {
        check(BackgroundRequest(words) == nil, "still does not: \(words)")
    }
    // An app named between the quotes of another language is not one the user asks for.
    check(BackgroundRequest("Schreib im Hintergrund „Open Mail“ in Notizen")?.mayOpen("Mail", known: []) == false, "quoted text cannot open an app, in German")

    // What Holo chose, checked against the user's words: "this window", then an app by its name.
    func start(_ words: String, _ target: String, app: String = "") -> BackgroundRequest.Destination? {
        let choice = #"{"target":"\#(target)","app":"\#(app)","report":true,"then":[]}"#
        return try? BackgroundRequest(words)?.parse(.init(id: "1", name: "background_target", arguments: choice)).destination
    }
    let here: [String: (here: [String], not: String)] = [
        "de": (["Im Hintergrund: fasse dieses Fenster zusammen", "Übersetze das hier im Hintergrund"], "Such im Hintergrund einen Flug nach Lissabon"),
        "es": (["En segundo plano, resume esta ventana", "Corrige la página abierta en segundo plano"], "Mira si está libre el hotel en segundo plano"),
        "it": (["In background, riassumi questa finestra", "Riassumi questo in background"], "Cerca in background un volo per questo sabato"),
        "pt": (["Em segundo plano, resume esta janela", "Traduz isto em segundo plano"], "Faz isso em segundo plano"),
        "nl": (["Vat dit venster samen op de achtergrond", "Vat dit samen op de achtergrond"], "Zoek op de achtergrond een vlucht naar Lissabon"),
        "pl": (["W tle podsumuj to okno", "Podsumuj to w tle"], "Zrób to w tle"),
        "sv": (["I bakgrunden, sammanfatta det här fönstret", "Sammanfatta detta i bakgrunden"], "Kolla i bakgrunden om hon har svarat"),
        "no": (["Oppsummer dette vinduet i bakgrunnen", "Oppsummer dette i bakgrunnen"], "Finn et fly til Lisboa i bakgrunnen"),
        "fi": (["Tiivistä tämä ikkuna taustalla", "Käännä avoin sivu ja tämä teksti taustalla"], "Etsi taustalla lento Lissaboniin"),
        "ar": (["في الخلفية، لخص هذه النافذة", "لخص الصفحة المفتوحة في الخلفية"], "ابحث في الخلفية عن رحلة إلى لشبونة"),
        "hi": (["बैकग्राउंड में इस विंडो का सारांश दो", "background mein is page ka summary do"], "बैकग्राउंड में लिस्बन की फ्लाइट ढूंढो"),
        "ja": (["バックグラウンドでこのウィンドウを要約して", "今開いているページをバックグラウンドで翻訳して"], "バックグラウンドでリスボン行きの便を調べて"),
        "ko": (["백그라운드에서 이 창을 요약해 줘", "지금 보고 있는 페이지를 백그라운드에서 번역해 줘"], "백그라운드에서 이메일 확인해 줘"),
    ]
    for (code, phrases) in here.sorted(by: { $0.key < $1.key }) {
        for words in phrases.here { check(start(words, "current") == .current, "\(code), the window in front: \(words)") }
        check(BackgroundRequest(phrases.not) != nil && start(phrases.not, "current") == nil, "\(code), not the window in front: \(phrases.not)")
    }
    for (words, app) in [
        ("バックグラウンドでSafariで天気を調べて", "Safari"), ("백그라운드에서 Safari로 날씨를 찾아줘", "Safari"), ("Avaa sivu Safarissa taustalla", "Safari"),
        ("Lisää rivi TextEditiin taustalla", "TextEdit"), ("في الخلفية، افتح الصفحة بSafari", "Safari"),
        ("Im Hintergrund, öffne die Seite in Safari", "Safari"),
    ] { check(start(words, "app", app: app) == .app(app), "named: \(app) in \(words)") }
    for (words, app) in [
        ("Finde im Hintergrund meine Mailbox-Nummer", "Mail"), ("In the background, look up Safaricom", "Safari"), ("Etsi taustalla safarimatka", "Safari"),
        ("バックグラウンドでMailboxを調べて", "Mail"),
    ] { check(start(words, "app", app: app) == nil, "not named: \(app) in \(words)") }
}
