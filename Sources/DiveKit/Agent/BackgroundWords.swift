import Foundation

/// The words that send a request to the background, in the languages Hover hears beside English and French, which BackgroundRequest reads.
///
/// `asks` is "in the background", `free` is "while I work" and "without using my mouse". What people say of a background with the same
/// words when they want no work there (`except`) is taken out first: what is left asks, or not.
///
/// The words are written as people write them. `fold` drops the accents, and makes one of the letters that Arabic and Hindi type in two
/// ways, on both sides.
struct BackgroundWords {
    let code: String
    private let asks, except: NSRegularExpression
    /// "This window", "here": what the user has in front of them.
    private let here: NSRegularExpression
    private let dictated: NSRegularExpression?
    /// Japanese has no spaces, and Korean puts them where it likes: both are read without any.
    private let tight: Bool

    /// In `except`, `%` stands for `asks`, and `&` for `asks` or `free`.
    private init(_ code: String, asks: String, free: String, here: String, except: [String], dictated: String? = nil, tight: Bool = false) {
        func compiled(_ pattern: String) -> NSRegularExpression {
            let whole = pattern.replacingOccurrences(of: "&", with: "(?:%|\(free))").replacingOccurrences(of: "%", with: "(?:\(asks))")
            return try! NSRegularExpression(pattern: Self.fold(whole))
        }
        self.code = code
        self.asks = compiled(tight ? "&" : #"\b&\b"#)
        // Korean ties its particles to the noun, and Japanese has no words to tell apart.
        self.here = compiled(code == "ja" ? here : code == "ko" ? #"\b(?:\#(here))"# : #"\b(?:\#(here))\b"#)
        self.except = compiled(except.map { "(?:\($0))" }.joined(separator: "|"))
        self.dictated = dictated.map(compiled)
        self.tight = tight
    }

    /// The rows worth reading for these words, folded. Most voice partials have none.
    static func rows(for folded: String) -> [BackgroundWords] {
        // By hand: this is done on every partial, and `range(of:)` takes 20 times as long.
        Array(folded.utf8).withUnsafeBufferPointer { text in
            func has(_ hint: [UInt8]) -> Bool {
                guard text.count >= hint.count else { return false }
                return (0...text.count - hint.count).contains { start in
                    text[start] == hint[0] && hint.indices.allSatisfy { text[start + $0] == hint[$0] }
                }
            }
            return all.filter { $0.hints.contains(where: has) }.map { $0.row() }
        }
    }

    /// Whether these words (`Self.words`) ask for work in the background. Nil when this language says nothing of one.
    func asked(in words: String, quoting: Bool) -> Bool? {
        let said = tight ? words.filter { $0 != " " && $0 != "," } : words
        func matches(_ rule: NSRegularExpression, _ text: String) -> Bool {
            rule.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        guard matches(asks, said) else { return nil }
        // "Type in the background", with no quotes around the words to type.
        if !quoting, let dictated, matches(dictated, said) { return false }
        return matches(asks, except.stringByReplacingMatches(in: said, range: NSRange(said.startIndex..., in: said), withTemplate: " , "))
    }

    /// Whether a request for work in the background is about the window in front of the user, in a language of these rows.
    static func pointsHere(_ text: String) -> Bool {
        let words = words(text), range = NSRange(words.startIndex..., in: words)
        return rows(for: fold(text)).contains { $0.asked(in: words, quoting: true) != nil && $0.here.firstMatch(in: words, range: range) != nil }
    }

    static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in ActionGate.fold(text).unicodeScalars {
            switch scalar.value {
            case ..<0x600: out.append(scalar)
            case 0x64B...0x655, 0x640, 0x93C: break  // vowel marks, the stroke that widens a word, and the dot under a Hindi letter
            case 0x622, 0x623, 0x625: out.append("\u{627}")  // آ أ إ
            case 0x624: out.append("\u{648}")  // ؤ
            case 0x626, 0x649: out.append("\u{64A}")  // ئ ى
            case 0x629: out.append("\u{647}")  // ة
            case 0x901: out.append("\u{902}")  // ँ
            case 0x958...0x95F: out.append(Array("कखगजडढफय".unicodeScalars)[Int(scalar.value) - 0x958])
            default: out.append(scalar)
            }
        }
        return String(out)
    }

    /// The words of a request, with a comma where its clauses end: "No, do it in the background" is no "don't".
    static func words(_ text: String) -> String {
        var out = ""
        // In Finnish "älä avaa" is don't open, and "ala avata" start to open: told apart before the accents go.
        let told = text.replacingOccurrences(of: #"\bäl(?:ä|kää)\b"#, with: "ei", options: [.regularExpression, .caseInsensitive])
        let scalars = Array(fold(told).unicodeScalars)
        for (i, scalar) in scalars.enumerated() {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
            } else {
                let ends =
                    "\n—–、。！？".unicodeScalars.contains(scalar)
                    || ",.;:!?…،؛؟।".unicodeScalars.contains(scalar) && (i + 1 == scalars.count || CharacterSet.whitespacesAndNewlines.contains(scalars[i + 1]))
                out += ends ? " , " : " "
            }
        }
        // German, Polish and Finnish write a comma before "that": it ends nothing.
        out = out.replacingOccurrences(of: " , +(?=(?:dass|ze|zeby\\w*|aby\\w*|etta|ettei|ettet) )", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " , +\(please) +, ", with: " ", options: .regularExpression)
            .replacingOccurrences(of: please, with: " ", options: .regularExpression)
        return out.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
    }
    private static let please =
        fold(
            #"\b(?:bitte|danke|por favor|porfa|gracias|per favore|per piacere|grazie|obrigad[oa]|alsjeblieft|alstublieft|graag|proszę|dziękuję|snälla|tack"#
                + #"|takk|vær så snill|kiitos|من فضلك|لو سمحت|رجاء|شكرا|कृपया|प्लीज|धन्यवाद|please|plz)\b"#)

    // MARK: the languages

    /// A language that builds its sentences as English does, or nearly. Each argument is what may be said, separated by bars:
    /// - `here`: "this window". Not a bare "this" where it is as often "it".
    /// - `not`: also `never`; `what`: "what is", "what runs"; `how`: "how do I".
    /// - `play`, `music`: "play", and what plays. `on`: "turn on", "run", which play only with `music`.
    /// - `put`, `picture`: "put", "add", and what goes behind the rest of a page. `into`: the words that say where else it goes, which make
    ///   it work. `after`: what may still follow "in the background" then, such as the end of a German verb.
    /// - `and`: something else to do follows.
    /// - `of`: "of the picture", after "in the background".
    /// - `write`: "type", "write", "say", "translate".
    private static func like(
        _ code: String, asks: String, free: String, here: String, not: String, what: String, how: String, play: String, on: String = "", music: String,
        put: String, picture: String, into: String, after: String = "", and: String, of: String = "", write: String, more: [String] = []
    ) -> BackgroundWords {
        let or = "oder|o|u|ni|oppure|ou|nem|of|lub|albo|ani|eller|tai|eikä|أو"
        let gap = #"(?: (?!(?:\#(and)|\#(into))\b)\w+)"#, things = #"(?:\#(picture)|\#(music))\b"#
        return .init(
            code, asks: asks, free: free, here: here,
            except: more + (of.isEmpty ? [] : [#"\b% (?:\#(of))\b"#]) + [
                #"\b(?:\#(not)) (?:\w+ ){0,6}&\b"#, #"\b& (?:\w+ )?(?:\#(not))$"#,
                // "Don't open Safari, Notes or Mail in the background": these commas are inside a list.
                #"\b(?:\#(not)) (?:\w+ ){1,3}(?:, (?:\w+ ){1,2})+(?:\#(and)|\#(or)) (?:\w+ ){1,2}&\b"#,
                #"^(?:\#(what)) (?:\w+ ){0,3}%\b"#, #"^(?:\#(how)) (?:\w+ )*&\b"#,
                #"^(?:\#(play)) (?!.*\b(?:\#(and))\b).*%\b"#,
                #"^(?!%\b)(?=.*\b(?:\#(on.isEmpty ? play : play + "|" + on))\b)(?=.*\b(?:\#(music))\b)(?!.*\b(?:\#(and))\b).*%\b"#,
                #"\b(?:\#(put))\#(gap){0,4}? \#(things)\#(gap){0,6}? %\b(?=(?: (?:\#(after)))?(?: (?:\#(and))\b| ,|$))"#,
                #"\b\#(things)\#(gap){0,3}? % (?:\#(put))$"#,
            ],
            dictated: #"^(?:\#(write)) %$"#)
    }

    /// One of the hints is in every sentence that can ask. They keep the rest from being read, and each language from being made ready before
    /// it is spoken.
    private static let all: [(hints: [[UInt8]], row: () -> BackgroundWords)] = [
        (["hintergrund", "im background", "arbeite", "maus", "cursor", "zeiger", "bildschirm"], { german }),
        (["segundo plano", "en background", "fondo", "mientras", "raton", "mouse", "cursor", "puntero", "pantalla"], { spanish }),
        (["in background", "secondo piano", "sottofondo", "sfondo", "mentre", "mouse", "cursore", "puntatore", "schermo"], { italian }),
        (["segundo plano", "plano de fundo", "em background", "fundo", "enquanto", "mouse", " rato", "cursor", "ponteiro", "tela", "ecra"], { portuguese }),
        (["achtergrond", "de background", "terwijl", "muis", "cursor", "scherm"], { dutch }),
        (["w tle", "pracuj", "pracow", "mojej pracy", "mysz", "kursor", "ekranu"], { polish }),
        (
            ["i bakgrund", "bakgrundsuppgift", "medan jag", "samtidigt som", "under tiden", "musen", "min mus", "muspek", "pekaren", "markoren", "skarm"],
            { swedish }
        ),
        (["bakgrunn", "mens jeg", "mens eg", "samtidig som", "musa", "musen", "min mus", "musepek", "pekeren", "markoren", "skjerm"], { norwegian }),
        (["tausta", "toita", "tyosk", "jatkan ty", "hiir", "kursori", "nayttoani", "ruutuani"], { finnish }),
        (["خلفية", "بينما", "وأنا", "عملي", "شغلي", "ماوس", "الفأرة", "فأرتي", "المؤشر", "شاشتي"], { arabic }),
        (["बैकग्रा", "पृष्ठभूमि", "background m", "background में", "काम", "kaam", "माउस", "कर्सर", "स्क्रीन", "mouse", "cursor"], { hindi }),
        (["バックグラ", "裏", "背景で", "作業", "仕事", "働いて", "マウス", "カーソル", "ポインタ", "画面"], { japanese }),
        (["백그라운드", "뒤에서", "배경에서", "동안", "마우스", "커서", "포인터", "화면"], { korean }),
    ].map { hints, row in (hints.map { Array(fold($0).utf8) }, row) }

    private static let german = like(
        "de",
        asks: "im hintergrund(?:modus)?|im background|als hintergrund(?:aufgabe|prozess)|^hintergrundaufgabe",
        free: #"(?:während|waehrend|solange) ich (?:\w+ ){0,3}(?:weiter)?arbeite|(?:während|waehrend) ich am arbeiten bin|ohne meine maus"#
            + "|ohne (?:mir )?(?:meine|die|meinen|den|mein) (?:maus|mauszeiger|zeiger|cursor|bildschirm)"
            + " (?:zu (?:benutzen|nutzen|verwenden|bewegen|nehmen|übernehmen|belegen|berühren)|wegzunehmen|anzufassen)",
        here: #"dies(?:e|er|es|en|em)?|das hier|hier|aktuell\w*|(?:geöffnet|offen|sichtbar)\w* (?:\w*fenster|\w*seite|tab|dokument|datei)"#,
        not: "nicht|nie|niemals|nichts(?= im)",
        what: #"was (?:ist|läuft|passiert|macht|steht|sieht man|siehst du)|wer (?:ist|steht)|läuft|welche \w+ (?:laufen|sind)"#,
        how: "wie", play: "spiel|spiele|spielst|spielen|abspielen", on: "laufen|anmachen|mach(?= .* an$)",
        music: "musik|hintergrundmusik|jazz|klassik|radio|podcasts?|lied|lieder|songs?",
        put: "setz|setze|setzen|stell|stelle|stellen|leg|lege|legen|pack|packe|packen|platzier|platziere|platzieren|füg|füge|einfügen|hinzufügen"
            + "|bring|bringe|verschieb|verschiebe|verschieben|kleb|klebe|mach|mache",
        picture: #"\w*bild|\w*bilder|\w*fotos?|photos?|\w*videos?|\w*logos?|icons?|symbole?|zeichnung|grafik|illustration|screenshots?|rechtecke?"#
            + "|quadrate?|kreise?|dreiecke?|sterne?|formen|ebenen?|farben?|farbverlauf|muster|wasserzeichen|fenster",
        into: "in|im|ins|auf|an|ans|am|zu|zum|zur|nach|unter|bei", after: "ein|hin|rein|an|ab|hinzu|dazu", and: "und|dann|danach",
        of: #"(?:des|der|dieses|dieser|meines|meiner|vom|von|eines|einer) (?:\w+ ){0,2}?(?:\w*bild(?:es|s)?|\w*fotos?|folie|seite|präsentation|videos?)"#,
        write: "(?:schreib|schreibe|tipp|tippe|diktier|diktiere|sag|sage|übersetz|übersetze)(?: die (?:wörter|worte))?")

    private static let spanish = like(
        "es",
        asks: "en (?:segundo plano|background)|(?:como|en) tarea de fondo|^tarea (?:de fondo|en segundo plano)"
            + #"|(?:hazlo|hacerlo|haz (?:esto|eso)|trabaja|trabajar|ejecútalo|búscalo)(?: \w+){0,3}? (?:de|en el|en) fondo"#,
        free: "mientras (?:yo )?(?:(?:sigo|continúo|estoy|siga) )?(?:trabajo|trabajando)"
            + "|sin (?:usar|utilizar|mover|tocar|ocupar|quitarme|coger|cogerme|tomar|controlar|que (?:uses|muevas|toques|ocupes))(?: el control)?"
            + "(?: (?:de|del|mi|el))* (?:ratón|mouse|cursor|puntero|(?<=mi )pantalla)",
        here:
            #"est[ae] (?:\w+ )?(?:ventana|página|pestaña|documento|app|aplicación|archivo|pantalla|texto|artículo|lista|tabla|hoja|correo|mensaje|formulario|vídeo|sitio|web|pdf)"#
            + "|esto|aquí|actual|(?:ventana|página|pestaña|documento|archivo) (?:abiert[ao]|visible)",
        not: #"no(?! (?:haz|hazlo|mejor)\b)|nunca|jamás"#,
        what: #"qué (?:es|hay|está|pasa|ocurre|corre|sucede|se)|quién (?:es|está|hay|sale)|qué \w+ (?:están|hay|corren|se)|hay algo"#, how: "cómo(?! tarea)",
        play: #"reproduce|reproducir|reproduzcas|toca(?! en\b)|tocar|suene"#, music: "música|jazz|radio|canción|canciones|podcasts?",
        put: "pon|poner|ponme|pongas|coloca|colocar|mueve|mover|inserta|insertar|agrega|agregar|añade|añadir|pega|pegar|mete|meter",
        picture: "imagen|imágenes|fotos?|fotografías?|vídeos?|logos?|logotipos?|iconos?|dibujos?|ilustración|capturas?|formas?|rectángulos?|cuadrados?"
            + "|círculos?|triángulos?|estrellas?|capas?|color|colores|degradados?|textura|ventanas?",
        into: "en|a|al|sobre|bajo|dentro", and: "y|e|luego|después",
        of: #"(?:de|del) (?:\w+ ){0,2}?(?:imagen|foto|fotografía|página|diapositiva|presentación|vídeo)"#,
        write: "(?:escribe|teclea|dicta|di|traduce)(?: las palabras)?")

    private static let italian = like(
        "it",
        asks: "in (?:background|secondo piano)|^attività in background"
            + #"|(?:lavora|lavorare|fallo|farlo|fai (?:questo|tutto)|eseguilo|cercalo)(?: \w+){0,3}? (?:in sottofondo|sullo sfondo)"#,
        free: "mentre (?:io )?(?:lavoro|continuo a lavorare|sto lavorando)"
            + "|senza (?:usare|utilizzare|muovere|toccare|prendere|prendermi|occupare|spostare|rubarmi)(?: il controllo)?(?: (?:del|dello|il|lo|mio))*"
            + " (?:mouse|cursore|puntatore|(?<=mio )schermo)",
        here:
            #"quest[ao] (?:\w+ )?(?:finestra|pagina|scheda|documento|app|applicazione|file|schermata|schermo|testo|articolo|lista|elenco|tabella|foglio|mail|email|messaggio|modulo|video|sito|pdf)"#
            + "|questo(?= in| ,|$)|qui|corrente|attuale|(?:finestra|pagina|scheda|documento|file) (?:apert[ao]|visibile)",
        not: "non|mai",
        what: #"(?:che )?cosa (?:c e|sta|succede|gira|è|si)|cos è|chi (?:c e|è)|che (?:c e|succede|gira)|(?:quali|che) \w+ (?:sono|girano|stanno|ci)"#,
        how: "come(?! attività)", play: "riproduci|riprodurre|suona|suonare", music: "musica|jazz|radio|canzone|canzoni|podcast",
        put: "metti|mettere|mettimi|posiziona|posizionare|sposta|spostare|inserisci|inserire|aggiungi|aggiungere|incolla|incollare|porta|portare",
        picture: "immagin[ei]|foto|fotografi[ae]|video|logo|icon[ae]|disegn[oi]|illustrazion[ei]|schermat[ae]|screenshot|form[ae]|rettangol[oi]"
            + "|quadrat[oi]|cerchio|cerchi|triangol[oi]|stell[ae]|livell[oi]|color[ei]|sfumatura|texture|finestr[ae]",
        into: "in|nel|nella|nello|nell|nei|nelle|su|sul|sulla|sullo|al|allo|alla|all|agli|sotto|dentro", and: "e|ed|poi|quindi",
        of: #"(?:di|del|della|dello|dell) (?:\w+ ){0,2}?(?:immagine|foto|fotografia|pagina|diapositiva|presentazione|video)"#,
        write: "(?:scrivi|digita|detta|di|traduci)(?: le parole)?")

    private static let portuguese = like(
        "pt",
        asks: "em (?:segundo plano|plano de fundo|background)|(?:como|em) tarefa de fundo|^tarefa (?:de fundo|em segundo plano)"
            + #"|(?:faz|faça|fazer|trabalha|trabalhe|trabalhar|executa|execute|roda|rode)(?: \w+){0,3}? (?:no|de|em) fundo"#,
        free: "enquanto (?:eu )?(?:trabalho|(?:continuo|estou|estiver|sigo) (?:a )?trabalha(?:r|ndo))"
            + "|sem (?:usar|utilizar|mexer|mover|tocar|ocupar|tomar|tirar|pegar|roubar|controlar|que (?:uses|mexas))(?: (?:o )?control[eo])?"
            + "(?: (?:com|no|na|do|da|de|o|a|em|meu|minha))* (?:mouse|rato|cursor|ponteiro|(?<=minha )tela|(?<=meu )ecrã)",
        here:
            #"(?:d|n)?es(?:t|s)[ae] (?:\w+ )?(?:janela|página|aba|separador|guia|documento|app|aplicativo|aplicação|ficheiro|arquivo|tela|ecrã|texto|artigo|lista|tabela|planilha|folha|email|mensagem|formulário|vídeo|site|pdf)"#
            + "|isto|(?<!(?:faz|faça|fazer|roda|rode) )isso|aqui|atual|(?:janela|página|aba|documento|arquivo|ficheiro) (?:abert[ao]|visível)",
        not: "não|nunca|jamais",
        what: #"(?:o )?que (?:é que )?(?:está|há|tem|roda|acontece|se passa|é)|quem (?:está|é)|(?:que|quais) \w+ (?:estão|rodam|correm|há)"#,
        how: "como(?! tarefa)", play: "toca|toque(?! (?:n[oa]|em) )|tocar|reproduz|reproduza|reproduzir", music: "músicas?|jazz|rádio|canção|canções|podcasts?",
        put: "põe|ponha|coloca|coloque|colocar|mete|meter|move|mova|mover|insere|insira|inserir|adiciona|adicione|adicionar|cola|cole|colar|bota|bote|botar",
        picture: "imagem|imagens|fotos?|fotografias?|vídeos?|logos?|logotipos?|[ií]cones?|desenhos?|ilustração|capturas?|formas?|retângulos?|quadrados?"
            + "|círculos?|triângulos?|estrelas?|camadas?|cor|cores|gradiente|textura|janelas?",
        into: "em|no|na|nos|nas|num|numa|ao|aos|sobre|sob|dentro|para|pra", and: "e|depois|então",
        of: #"(?:de|do|da|desta|deste|dessa|desse) (?:\w+ ){0,2}?(?:imagem|foto|fotografia|página|slide|diapositivo|apresentação|vídeo)"#,
        write: "(?:escreve|escreva|digita|digite|dita|dite|diz|diga|traduz|traduza)(?: as palavras)?")

    private static let dutch = like(
        "nl",
        asks: "(?:op|in) (?:de )?achtergrond|(?:op|in) de background|als achtergrond(?:taak|proces)|^achtergrondtaak",
        free: #"terwijl ik (?:(?!naar|op|van)\w+ ){0,3}(?:werk|doorwerk|verderwerk|blijf werken)|zonder mijn muis"#
            + "|zonder (?:mijn|de) (?:muis|muisaanwijzer|cursor|scherm) (?:te (?:gebruiken|bewegen|pakken|verplaatsen|bezetten)|over te nemen|af te pakken|aan te raken)"
            + "|zonder gebruik (?:te maken )?van (?:mijn|de) muis",
        here:
            #"(?:dit|deze) (?:\w+ )?(?:venster|pagina|tabblad|document|app|bestand|scherm|tekst|artikel|lijst|tabel|blad|mail|bericht|formulier|video|site|website|pdf)"#
            + "|dit samen|hier|huidige|(?:open|geopende|zichtbare) (?:venster|pagina|document|tabblad|bestand)",
        not: "niet|nooit", what: #"wat (?:is|draait|gebeurt|loopt|staat|zie je)|wie (?:is|staat)|draait er|welke \w+ (?:draaien|zijn|lopen|staan)"#, how: "hoe",
        play: "speel|spelen|afspelen", on: "draai", music: #"\w*muziek|jazz|radio|liedjes?|podcasts?|nummers?"#,
        put: "zet|zetten|plaats|plaatsen|leg|leggen|stel|voeg|toevoegen|invoegen|verplaats|verplaatsen|plak|plakken|breng",
        picture:
            #"\w*afbeelding|\w*afbeeldingen|plaatjes?|\w*fotos?|\w*videos?|\w*logos?|icoon|iconen|tekening|tekeningen|illustratie|screenshots?|vorm|vormen"#
            + "|rechthoek|vierkant|cirkels?|driehoek|ster|sterren|laag|lagen|kleur|kleuren|patroon|watermerk|venster|vensters",
        into: "in|op|aan|bij|naar|onder|binnen|tot", after: "aan|op|toe|in|neer", and: "en|dan|daarna",
        of: #"van (?:\w+ ){0,2}?(?:afbeelding|foto|plaatje|pagina|dia|presentatie|video)"#, write: "(?:schrijf|typ|type|dicteer|zeg|vertaal)(?: de woorden)?")

    private static let polish = like(
        "pl",
        asks: "w tle",
        // Not "kiedy pracuję": "check when I work next week". Nor does "nie ruszając myszką" say no.
        free: "(?:podczas gdy|w czasie gdy|gdy) (?:ja )?(?:(?:dalej|nadal|wciąż) )?(?:pracuję|będę pracowa[ćłl]a?)|kiedy (?:ja )?(?:dalej|nadal|wciąż) pracuję"
            + "|(?:podczas|w trakcie) mojej pracy"
            + "|(?:bez (?:używania|użycia|ruszania|poruszania|przejmowania|zabierania|zajmowania|dotykania)|nie (?:używając|ruszając|zabierając|przejmując|zajmując))"
            + "(?: mi)?(?: (?:mojej|mojego|moją|moim))? (?:myszki|myszy|myszką|myszą|kursora|kursorem|(?<=mojego )ekranu)",
        here:
            #"(?:to|tego|tym|ta|tę|tą|tej|ten) (?:\w+ )?(?:okn\w*|stron\w*|kart\w*|dokument\w*|aplikacj\w*|plik\w*|ekran\w*|tekst\w*|artykuł\w*|list\w*|tabel\w*|arkusz\w*|mail\w*|wiadomoś\w*|formularz\w*|film\w*|pdf\w*)"#
            + #"|(?<!(?:zrób|zrobić|zrobił) )to(?= w tle)|tutaj|tu|bieżąc\w*|aktualn\w*|otwart\w* (?:okn\w*|stron\w*|dokument\w*|plik\w*)"#,
        not: #"nie(?! (?:\w+ając|zrób)\b)|nigdy"#,
        what: #"co (?:to|jest|działa|się|leci|robi|widać)|kto (?:to|jest|stoi)|czy coś|(?:jakie|które) \w+ (?:działają|są)"#, how: "jak",
        play: "graj|zagraj|odtwórz|odtwarzaj|puść|puszczaj", on: "włącz", music: "muzyk[aęi]|jazz|radio|piosenk[aęi]|podcast",
        put: "umieść|umieścić|wstaw|wstawić|dodaj|dodać|połóż|ustaw|ustawić|przenieś|wklej|daj|wrzuć",
        picture:
            "zdjęci[ae]|obraz|obrazek|obrazy|fotografi[ęa]|fotk[ęai]|wideo|film|logo|ikon[aęy]|rysunek|rysunki|ilustracj[aęe]|zrzut|kształty?|prostokąt|kwadrat"
            + "|koło|okrąg|trójkąt|gwiazd[aęy]|gwiazdk[aęi]|warstw[aęy]|kolory?|gradient|wzór|okno|okna",
        into: "w|we|na|do|pod|przy", and: "i|oraz|a|potem|następnie",
        // Without "this", it is also "the photos" of "download the photos in the background".
        of: "(?:tego|tej) (?:zdjęcia|obrazu|obrazka|slajdu|strony|prezentacji|filmu)", write: "(?:napisz|wpisz|podyktuj|powiedz|przetłumacz)(?: słowa)?")

    private static let swedish = like(
        "sv",
        asks: "i bakgrunden|i bakgrund|som (?:en )?bakgrundsuppgift|^bakgrundsuppgift",
        free: #"(?:medan|samtidigt som|under tiden) jag (?:(?:\w+ )?(?:jobbar|arbetar)|fortsätter (?:att )?(?:jobba|arbeta))"#
            + "|utan att (?:du )?(?:använda|använder|röra|rör|ta|tar|flytta|flyttar|låna|lånar)(?: över)?(?: min)? (?:mus|musen|muspekare|muspekaren|pekaren|markören|skärm|skärmen)",
        // Not "här" alone: without its accent it is "has".
        here:
            #"(?:det här|den här|detta|denna) (?:\w+ )?(?:fönstret|fönster|sidan|sida|fliken|flik|dokumentet|dokument|appen|filen|fil|skärmen|texten|text|artikeln|artikel|listan|lista|tabellen|arket|mejlet|mejl|meddelandet|formuläret|videon|webbplatsen|sajten|pdfen|pdf)"#
            + #"|(?:det här|detta)(?= i bakgrund)|aktuell\w*|nuvarande|(?:aktiva|synliga) (?:fönstret|sidan|dokumentet|fliken)"#,
        not: "inte|aldrig|ej", what: #"vad (?:är|finns|körs|händer|pågår|gör|står|syns)|vem (?:är|står)|körs något|vilka \w+ (?:är|körs|kör|finns)"#,
        how: "hur",
        play: "spela|spelar", music: "musik|musiken|jazz|radio|radion|låtar|låten|podd|podden",
        put: "sätt|sätta|sätt in|sätt på|lägg|lägg in|lägg till|lägga|lägga till|ställ|placera|infoga|flytta|klistra|klistra in",
        picture:
            #"\w*bild|\w*bilden|\w*bilder|\w*bilderna|\w*foto|\w*fotot|\w*foton|\w*logga|\w*loggan|\w*logotyp|\w*logotypen|logon?|videon?|ikon|ikonen|ritning"#
            + "|teckning|illustration|rektangel|kvadrat|cirkel|triangel|stjärna|lager|lagret|färg|färgen|mönster|vattenstämpel|fönster|fönstret",
        into: "i|på|till|under|vid|hos", and: "och|sedan|sen", of: #"(?:på|av|i) (?:\w+ ){0,2}?(?:\w*bild|\w*bilden|\w*foto|\w*fotot)"#,
        write: "(?:skriv|diktera|säg|översätt)(?: orden)?")

    private static let norwegian = like(
        "no",
        asks: "i bakgrunnen|i bakgrunn|som (?:en )?bakgrunnsoppgave|^bakgrunnsoppgave",
        free: #"(?:mens|samtidig som) (?:jeg|eg) (?:(?:\w+ )?(?:jobber|jobbar|arbeider|arbeidar)|fortsetter? (?:med )?å (?:jobbe|arbeide))"#
            + "|(?:uten|utan) (?:å|at du) (?:bruke|bruker|røre|rører|ta|tar|flytte|flytter|låne|låner)(?: over)?(?: (?:min|mi))?"
            + " (?:mus|musa|musen|musepekeren|pekeren|markøren|skjerm|skjermen)",
        here:
            #"(?:dette|denne|det her|den her) (?:\w+ )?(?:vinduet|vindu|siden|side|fanen|fane|dokumentet|dokument|appen|filen|skjermen|teksten|artikkelen|listen|lista|tabellen|arket|e posten|eposten|meldingen|skjemaet|videoen|nettstedet|nettsiden|pdfen|pdf)"#
            + "|dette(?= i bakgrunn)|her|gjeldende|nåværende|(?:aktive|åpne|synlige) (?:vinduet|siden|dokumentet|fanen)",
        not: "ikke|aldri|ikkje", what: #"(?:hva|kva) (?:er|kjører|skjer|foregår|gjør|står|ser du)|hvem (?:er|står)|kjører noe|hvilke \w+ (?:er|kjører|går)"#,
        how: "hvordan|korleis", play: "spill|spille|spiller", music: "musikk|musikken|jazz|radio|radioen|sang|sanger|sangen|podkast",
        put: "sett|sett inn|sett på|sette|sette på|legg|legg inn|legg til|legge|legge til|plasser|plassere|flytt|flytte|lim|lim inn",
        picture:
            #"\w*bilde|\w*bildet|\w*bilder|\w*bildene|\w*foto|\w*fotoet|logo|logoen|video|videoen|ikon|ikonet|tegning|illustrasjon|rektangel|kvadrat|sirkel"#
            + "|trekant|stjerne|laget|farge|fargen|mønster|vannmerke|vindu|vinduet",
        into: "i|på|til|under|ved|hos", and: "og|så|deretter", of: #"(?:på|av|i) (?:\w+ ){0,2}?(?:\w*bilde|\w*bildet|\w*foto|\w*fotoet)"#,
        write: "(?:skriv|dikter|si|oversett)(?: ordene)?")

    private static let finnish = like(
        "fi",
        asks: "taustalla|taustatehtävänä|taustaprosessina|tausta ajona|^taustatehtävä",
        free:
            #"(?:kun|sillä aikaa kun|samalla kun) (?:minä )?(?:teen (?:\w+ )?töitä|työskentelen|jatkan (?:töitä|työtä|työskentelyä))|työskennellessäni|tehdessäni töitä"#
            + "|(?:käyttämättä|liikuttamatta|koskematta|viemättä|ottamatta|varaamatta|valtaamatta)(?: minun)? (?:hiirtä|hiirtäni|hiireen|hiireeni|kursoria|kursoriani|näyttöäni|ruutuani)"
            + "|(?:hiirtä|hiirtäni|hiireen|hiireeni|kursoria|näyttöäni) (?:käyttämättä|liikuttamatta|koskematta|viemättä|varaamatta)",
        here: #"tämä|tämän|tässä|tästä|tähän|tätä|täällä|nykyi\w+|avoime\w+|aktiivi\w+|näkyvä\w*"#,
        not: #"ei|en|ala(?= (?:tee|etsi|hae|kirjoita|lähetä|avaa|lisää)\b)"#, what: "mitä|mikä|mitkä|kuka|ketkä|pyöriikö|onko", how: "miten|kuinka",
        play: #"soita(?! \w+lle\b)|soittaa|soimaan|soi|soida|toista|toistaa"#,
        music: "musiikki|musiikin|musiikkia|jazz|jazzia|radio|radiota|kappale|kappaleita|podcast|podcastia",
        put: "siirrä|laita|pane", picture: "ikkuna|ikkunan", into: #"\w+(?:een|iin|lle)"#, and: "ja|sitten", of: #"(?:oleva|näkyvä|pyörivä|toimiva|soiva)\w*"#,
        write: "(?:kirjoita|sanele|sano|käännä)(?: sanat)?",
        // "Behind" the picture, the decision, all this.
        more: [#"\b(?:\w*kuvan|\w*kuvassa|dian|esityksen|videon|kaiken|päätöksen|ilmiön|uutisen) %\b"#])

    private static let arabic = like(
        "ar",
        asks: "و?(?:في |ب)الخلفية|كمهمة خلفية|^مهمة خلفية",
        free: "(?:بينما|فيما) (?:أنا )?(?:أعمل|أشتغل|بشتغل|أواصل (?:العمل|عملي)|أكمل (?:العمل|عملي|شغلي)|أتابع (?:العمل|عملي))"
            + "|وأنا (?:أعمل|أشتغل|بشتغل|شغال|شغالة|عم أشتغل)|(?:أثناء|خلال) (?:عملي|شغلي)"
            + "|(?:بدون|دون|من غير) (?:أن |ما )?(?:استخدام|استعمال|تحريك|لمس|أخذ|تستخدم|تستعمل|تحرك|تلمس|تأخذ|السيطرة على|الاستيلاء على)"
            + " (?:الماوس|ماوسي|الفأرة|فأرتي|المؤشر|مؤشر الماوس|مؤشر الفأرة|شاشتي)",
        here:
            "(?:هذه|هذا|هذي|هاي) (?:النافذة|الصفحة|التبويب|المستند|الملف|التطبيق|الشاشة|النص|المقال|المقالة|القائمة|الجدول|الرسالة|البريد|النموذج|الفيديو|الموقع)"
            + "|(?:النافذة|الصفحة|الشاشة|الملف|المستند) (?:هذه|هذا|دي|ده|المفتوحة|المفتوح|الظاهرة)|هذا(?= في الخلفية)|هنا|الحالي|الحالية",
        not: "لا|ليس|مش|مو|بلاش|لن",
        what: #"(?:ما|ماذا|من|شو|ايش|وش)(?: (?:هو|هي|هذا|الذي))?(?: (?:يعمل|تعمل|يحدث|يوجد|يجري|يظهر|شغال))?|ايه (?:اللي )?\w+|هل (?:هناك|يوجد)"#
            + #"|ما (?:هي )?(?:التطبيقات|البرامج) (?:التي )?\w+"#,
        how: "كيف|ازاي", play: "اعزف", on: "شغل|شغلي|تشغيل", music: "موسيقى|الموسيقى|أغنية|أغاني|الأغاني|جاز|راديو|الراديو|بودكاست|قرآن|القرآن",
        put: "ضع|وضع|حط|أضف|إضافة|أدرج|انقل|الصق",
        picture:
            "صورة|الصورة|صور|الصور|صورتي|شعار|الشعار|فيديو|الفيديو|أيقونة|رسم|رسمة|الرسم|لقطة|شكل|مستطيل|مستطيلا|مربع|مربعا|دائرة|مثلث|نجمة|طبقة|لون|اللون|نافذة|النافذة",
        into: "في|على|إلى|داخل|تحت", and: #"ثم|و\w+"#, write: "(?:اكتب|اطبع|قل|ترجم)(?: (?:كلمات|عبارة))?")

    private static let hindi = BackgroundWords(
        "hi",
        asks: #"(?:बैकग्राउंड|बैकग्राउन्ड|बैकग्राउण्ड|पृष्ठभूमि|background) (?:में|मे|mein|mei)|background me(?! (?:and|or|on|in|at|with)\b)"#,
        free: #"जब(?: तक)? (?:मैं|मै|में) (?:\w+ ){0,3}?काम (?:कर|करता|करती|करूँ|करूँगा|करूँगी)|मेरे काम (?:करते|के|करने के) (?:समय|वक़्त|दौरान|हुए)"#
            + #"|jab(?: tak)? (?:main|mai|mein) (?:\w+ ){0,3}?kaam kar\w*"#
            + "|(?:माउस|कर्सर|मेरी स्क्रीन|mouse|cursor)(?: (?:का|को|ka|ko))?(?: (?:इस्तेमाल|उपयोग|प्रयोग|यूज़|use|istemal))? (?:किए|किये|हिलाए|छुए|लिए|kiye|hilaye|chhue) (?:बिना|बगैर|bina)"
            + "|(?:बिना|bina) (?:(?:मेरा|मेरे|मेरी|mera|mere|meri) )?(?:माउस|कर्सर|स्क्रीन|mouse|cursor)(?: (?:का|को|ka|ko))?(?: (?:इस्तेमाल|उपयोग|प्रयोग|यूज़|use|istemal))?"
            + " (?:किए|किये|हिलाए|छुए|लिए|kiye|hilaye|chhue)",
        here: #"(?:इस|इसी|यह|ये|is|iss|yeh|ye) (?:\w+ )?(?:विंडो|पेज|पृष्ठ|टैब|डॉक्यूमेंट|दस्तावेज़|ऐप|फ़ाइल|स्क्रीन|टेक्स्ट|लेख|आर्टिकल|लिस्ट|सूची|टेबल|मेल|ईमेल|मैसेज|संदेश|फ़ॉर्म|वीडियो|साइट|वेबसाइट"#
            + "|window|page|tab|document|app|file|screen|article|list|mail|email|message|form|video|site)|यहाँ|मौजूदा|वर्तमान|yahan|current|mojuda",
        except: [
            // The verb comes last, and "not" just before it.
            #"& (?:, )?(?:\w+ ){0,6}?(?:मत|mat)\b"#, #"% (?:नहीं|नही|ना|न|nahi|nahin|na)\b"#,
            #"% (?:(?:अभी|abhi) )?(?:क्या|कौन\w*|kya|kaun\w*)\b"#, #"^(?:क्या|kya) % (?:कुछ|कोई|kuch|koi)\b"#, #"\b(?:के|की|मेरे|ke|mere) %"#,
            #"\b(?:नहीं|नही|nahi|nahin) (?:चाह|chah)\w* (?:\w+ ){0,6}&"#, #"^(?!.*%).*&.*\b(?:कैसे|kaise)\b"#,
            #"^(?=.*\b(?:गाना|गाने|संगीत|म्यूज़िक|जैज़|रेडियो|भजन|gaana|gana|gaane|gane|music|jazz|radio)\b)"#
                + #"(?=.*\b(?:बजाओ|बजा|बजाना|चलाओ|चला|चलाना|लगाओ|लगा|प्ले|bajao|baja|chalao|chala|lagao|laga|play)\b)(?!.*\b(?:और|फिर|aur|phir)\b).*%"#,
            #"\b(?:\#(hindiPictures))(?: (?!(?:और|में|पर|aur|mein|par)\b)\w+){0,3} % (?:\#(hindiPut))\b"#,
            #"%(?: (?!(?:और|में|पर|aur|mein|par)\b)\w+){0,3} (?:\#(hindiPictures))(?: (?:को|ko))? (?:\#(hindiPut))\b"#,
        ],
        dictated: #"^% (?:लिखो|लिखें|टाइप करो|बोलो|likho|type karo|bolo)$"#)

    private static let japanese = BackgroundWords(
        "ja",
        // Not "での": the thing that goes on in the background, such as its updates. Nor behind a roof or a stage.
        asks: "(?:バックグラウンド|バックグランド)(?:で(?!の)|処理で|タスクとして)|(?<![の根地台脳表])裏(?:側)?で(?!の)|背景で(?=実行|処理|作業|動か)",
        free: "(?:作業|仕事)を?(?:続けてい?る|してい?る|する)(?:間|あいだ)|働いてい?る(?:間|あいだ)|(?:私|僕|俺|自分)[がの](?:作業|仕事)中に"
            + "|(?:マウス|カーソル|ポインター?)[をにはも]?(?:使わ|使用せ|使用し|動かさ|触ら|触れ|さわら|奪わ|取ら|操作せ|操作し)(?:ず|ないで|なくて)"
            + "|画面を?(?:使わ|占有せ|占有し|占領せ|占領し|奪わ|取ら)(?:ず|ないで)",
        here: "(?:この|今の|いまの|現在の|(?:開いて|表示して|見て)い?る)(?:ウィンドウ|ウインドウ|ページ|画面|タブ|文書|書類|ドキュメント|アプリ|ファイル|文章|テキスト|記事|リスト|一覧|表|シート|メール|メッセージ|フォーム|動画|サイト|pdf)"
            + "|これを|ここ|表示中",
        except: [
            // The verb comes last, with its "not". "Don't use my mouse" asks, "don't forget" is no "not".
            #"&(?!.*(?:マウス|カーソル|ポインタ|画面)).*(?:(?<!忘れ)ないで|しないように|ちゃだめ|てはだめ|ではいけない|(?:やめ|止め)て|(?:する|やる|開く)な)(?:ください|下さい|くれ|ほしい|欲しい|ね|よ)*$"#,
            "%(?:は(?:なく|ない|だめ|ダメ)|(?:なく|なくて)いい)", "%(?:今|いま)?(?:何|なに|どんな(?:アプリ|プロセス))", "%(?:動いてい?る|実行中|実行されて|起動してい?る|起動中)",
            "^(?=.*(?:音楽|曲|ジャズ|ラジオ|bgm|ポッドキャスト|クラシック))(?=.*(?:流し|流す|再生(?!リスト)|かけて|鳴らし)).*%", "^(?!.*%).*&.{0,12}(?:方法|やり方|どうすれば|どうやって)", "%と(?:入力|書|打|言)",
        ], tight: true)

    private static let korean = BackgroundWords(
        "ko",
        // Behind the scenes, not the third from the end.
        asks: "백그라운드(?:에서|상에서|작업으로)|백그라운드로(?=실행|돌려|돌리|처리|작업|진행|찾|검색|확인)|(?:뒤|배경)에서(?=조용히|몰래|실행|돌려|처리|작업|진행|알아서)",
        free: "(?:일|작업|업무)[을를]?(?:계속)?(?:하는|보는|할|하고있는)동안|(?:마우스|커서|포인터)[를을는]?(?:(?:쓰|사용하|움직이|건드리|만지|뺏|빼앗|가져가)지(?:않고|말고|않은채)|안(?:쓰|움직이|건드리)고)"
            + "|화면[을은]?(?:차지하|점유하|쓰|사용하|뺏|빼앗|가져가)지(?:않고|말고)",
        // "이메일" is an email, and "이 메일" this one.
        here: "(?:이|현재|지금) ?(?:창|페이지|화면|문서|앱|파일|기사|목록|사이트|동영상|pdf)|(?:이|현재) (?:탭|글|텍스트|표|시트|메일|이메일|메시지|양식|영상)"
            + "|이거|이것|이걸|여기|(?:지금|현재) (?:보는|보고 ?있는|열린|열려 ?있는)",
        except: [
            #"&(?!.*(?:마우스|커서|포인터|화면)).*(?<!잊)(?:지마|지말|면안돼|면안되)"#, "백그라운드(?:에서|로)?[는은가]?(?:말고|아니|안돼)",
            "%(?:지금)?(?:뭐|뭘|무엇|무슨|어떤).{0,8}?(?:돌아가|실행중|실행되|하고있|있어|있나|있지|일어나)", "%(?:실행중인|실행되는|돌아가는|돌아가고있는)",
            "^(?=.*(?:음악|노래|재즈|라디오|팟캐스트|클래식))(?=.*(?:틀어|틀고|재생(?!목록)|깔아|들려)).*%", "^(?!.*%).*&.{0,14}(?:방법|어떻게)", "%라고(?:써|쓰|입력|적|말)",
        ], tight: true)
    private static let hindiPictures =
        "फ़ोटो|तस्वीर|तस्वीरें|इमेज|चित्र|लोगो|वीडियो|आइकन|स्क्रीनशॉट|आयत|वृत्त|गोला|रंग|लेयर|विंडो|photo|tasveer|tasvir|image|picture|logo|video|rang|color"
    private static let hindiPut =
        "लगाओ|लगा|लगाना|लगाइए|डालो|डाल|डालना|डालिए|रखो|रख|रखना|रखिए|जोड़ो|जोड़|भरो|भर|सेट|lagao|laga|dalo|daalo|dal|daal|rakho|rakh|jodo|bharo|bhar|set"
}
