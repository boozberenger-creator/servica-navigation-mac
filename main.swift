// ===========================================================================
//  SERVICA, Servica Navigation pour Mac : le logiciel du cabinet
// ---------------------------------------------------------------------------
//  Le pendant Mac de logiciel-diare/navigation/Navigation.cs (Windows).
//  Une fenêtre à onglets (les onglets natifs de macOS) construite sur le
//  moteur de Safari (WKWebView), fourni avec macOS.
//
//  Le premier onglet est l'espace du cabinet. Il ne quitte jamais l'adresse
//  du cabinet : un lien vers un autre site s'ouvre dans un nouvel onglet. Le
//  bouton « + » de la barre d'onglets ouvre Google, et la barre d'adresse
//  cherche sur Google ce qui n'est pas une adresse.
//
//  Le verrou de poste : même calcul que le module Brave et que la version
//  Windows (empreinte HMAC-SHA256 de la tranche de cinq minutes, témoin
//  `servica-poste`, déclaration à /api/poste/declaration). La clé est gardée
//  dans le trousseau de macOS, jamais donnée aux pages.
//
//  Repris du module : le classement des téléchargements par client, et la
//  garde contre les adresses qui imitent celle du cabinet.
//
//  Fabriqué SUR LE MAC par construire.sh (outils de ligne de commande d'Xcode).
//  macOS 12 au moins.
// ===========================================================================

import Cocoa
import WebKit
import CryptoKit
import Security

enum Reglages {
    static let cabinet = "Diaré Avocat Inc."
    static let espaceParDefaut = "https://diare-avocat.vercel.app"
    static let entree = "/logiciel"
    static let tableau = "/admin"
    static let accueil = "https://www.google.com/"
    static let recherche = "https://www.google.com/search?q="
}

enum Couleurs {
    static func rvb(_ r: CGFloat, _ v: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r / 255, green: v / 255, blue: b / 255, alpha: 1)
    }
    static let petrole800 = rvb(11, 56, 66)
    static let pierre0 = rvb(254, 252, 251)
    static let encre = rvb(29, 43, 47)
    static let gris = rvb(88, 102, 106)
    static let eteint = rvb(184, 190, 192)
    static let vert = rvb(46, 125, 91)
    static let rouge = rvb(179, 38, 30)
    static let alerteFond = rvb(253, 237, 235)
}

// ===========================================================================
//  LE TROUSSEAU : la clé du poste, lisible par ce seul programme
// ===========================================================================
enum Trousseau {
    static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Servica Navigation",
        kSecAttrAccount as String: "cle-poste",
    ]

    static func lire() -> String {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var r: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess,
              let d = r as? Data, let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }

    static func ecrire(_ valeur: String) {
        SecItemDelete(base as CFDictionary)
        guard !valeur.isEmpty else { return }
        var a = base
        a[kSecValueData as String] = Data(valeur.utf8)
        SecItemAdd(a as CFDictionary, nil)
    }
}

// ===========================================================================
//  LE VERROU DE POSTE (même calcul que logiciel-diare/module/arriere-plan.js)
// ===========================================================================
final class Poste {
    static let partage = Poste()
    static let temoin = "servica-poste"

    var espace: String
    private(set) var cle: String
    var etat = "aucune", libelle = "", motif = ""
    var classer: Bool, ecarter: Bool
    var change: (() -> Void)?
    private var derniere = Date.distantPast
    private let defauts = UserDefaults.standard

    init() {
        let d = UserDefaults.standard
        let e = Poste.origine(d.string(forKey: "espace") ?? "")
        espace = e.isEmpty ? Reglages.espaceParDefaut : e
        cle = Trousseau.lire()
        classer = d.object(forKey: "classer") as? Bool ?? true
        ecarter = d.bool(forKey: "ecarter")
        etat = etatDeDepart()
    }

    private func etatDeDepart() -> String {
        if cle.isEmpty { return "aucune" }
        return Poste.demeler(cle).posteId.isEmpty ? "cabinet" : "attente"
    }

    /// Nouveaux réglages. collee nil : la clé enregistrée est gardée.
    func enregistrer(espace e: String, collee: String?, classer c: Bool, ecarter x: Bool) {
        espace = Poste.origine(e)
        if let k = collee { cle = k.trimmingCharacters(in: .whitespacesAndNewlines); Trousseau.ecrire(cle) }
        classer = c
        ecarter = x
        defauts.set(espace, forKey: "espace")
        defauts.set(c, forKey: "classer")
        defauts.set(x, forKey: "ecarter")
        etat = etatDeDepart()
        libelle = ""
        motif = ""
        derniere = .distantPast
        change?()
    }

    /// « https://hôte[:port] » en minuscules, ou "" si l'adresse n'est pas en https.
    static func origine(_ adresse: String) -> String {
        guard let u = URL(string: adresse.trimmingCharacters(in: .whitespacesAndNewlines)),
              u.scheme?.lowercased() == "https", let h = u.host?.lowercased() else { return "" }
        return "https://" + h + (u.port.map { ":\($0)" } ?? "")
    }

    /// « identifiant:clé » pour un poste déclaré, la clé seule pour une clé de cabinet.
    static func demeler(_ collee: String) -> (posteId: String, cle: String) {
        guard let i = collee.firstIndex(of: ":") else { return ("", collee.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return (String(collee[..<i]).trimmingCharacters(in: .whitespacesAndNewlines),
                String(collee[collee.index(after: i)...]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// L'identifiant de cette installation : tiré au sort une fois, gardé ensuite.
    private func installation() -> String {
        if let i = defauts.string(forKey: "installation"), !i.isEmpty { return i }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let i = String((0..<18).map { _ in alphabet.randomElement()! })
        defauts.set(i, forKey: "installation")
        return i
    }

    /// Même calcul que le serveur : HMAC-SHA256, base64url, 32 caractères.
    static func empreinte(_ c: String, _ message: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(c.utf8)))
        var s = Data(mac).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        while s.hasSuffix("=") { s.removeLast() }
        return String(s.prefix(32))
    }

    private static func tranche() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) / 300_000 }

    /// Pose la preuve du moment sur l'adresse du cabinet, puis appelle ensuite.
    func poserLaPreuve(_ store: WKHTTPCookieStore, declarer: Bool, ensuite: (() -> Void)? = nil) {
        guard !cle.isEmpty, let hote = URL(string: espace)?.host else { ensuite?(); return }
        let (posteId, c) = Poste.demeler(cle)
        let t = Poste.tranche()
        let valeur: String
        if !posteId.isEmpty {
            let id = installation()
            valeur = "\(t).\(posteId).\(id).\(Poste.empreinte(c, "\(t).\(id)"))"
            if declarer { declarerLePoste(store, posteId: posteId, c: c, id: id, t: t) }
        } else {
            valeur = "\(t).\(Poste.empreinte(c, String(t)))"
        }
        // Sans point devant le domaine : le témoin ne va qu'à l'adresse exacte du cabinet.
        let proprietes: [HTTPCookiePropertyKey: Any] = [
            .name: Poste.temoin, .value: valeur, .domain: hote, .path: "/",
            .secure: "TRUE", .expires: Date().addingTimeInterval(3600),
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteLax.rawValue,
        ]
        guard let k = HTTPCookie(properties: proprietes) else { ensuite?(); return }
        store.setCookie(k) { ensuite?() }
    }

    /// Dire au serveur que ce poste travaille. Seule sa réponse donne le vert.
    private func declarerLePoste(_ store: WKHTTPCookieStore, posteId: String, c: String, id: String, t: Int64) {
        guard Date().timeIntervalSince(derniere) >= 60, let url = URL(string: espace + "/api/poste/declaration") else { return }
        derniere = Date()
        let espaceAlors = espace
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let corps: [String: Any] = [
            "posteId": posteId, "installation": id, "tranche": t,
            "empreinte": Poste.empreinte(c, "\(t).\(id)"), "navigateur": "Servica Navigation (macOS)",
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: corps)
        URLSession.shared.dataTask(with: req) { data, reponse, erreur in
            DispatchQueue.main.async {
                // Hors ligne : la preuve locale suffit, on se tait.
                guard erreur == nil, let http = reponse as? HTTPURLResponse, espaceAlors == self.espace else { return }
                let d = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                if http.statusCode == 200 {
                    self.etat = "reconnu"
                    self.libelle = d?["libelle"] as? String ?? ""
                    self.motif = ""
                } else {
                    self.etat = [403: "bloque", 409: "autre-machine", 401: "inconnue"][http.statusCode] ?? "illisible"
                    self.libelle = ""
                    self.motif = d?["motif"] as? String ?? ""
                    // Le témoin retiré : le laisser ferait croire à une preuve valable.
                    store.getAllCookies { tous in for k in tous where k.name == Poste.temoin { store.delete(k) } }
                }
                self.change?()
            }
        }.resume()
    }

    func court() -> String {
        switch etat {
        case "reconnu": return libelle.isEmpty ? "Poste déclaré" : "Poste déclaré : " + libelle
        case "cabinet": return "Clé de cabinet posée"
        case "attente": return "Vérification du poste"
        case "bloque": return "Poste bloqué"
        case "autre-machine": return "Clé déjà scellée ailleurs"
        case "inconnue": return "Clé refusée"
        case "illisible": return "La plateforme n’a pas répondu"
        default: return "Poste à régler"
        }
    }

    func long() -> String {
        switch etat {
        case "reconnu": return "La plateforme reconnaît ce poste. L’espace de travail s’ouvre."
        case "cabinet": return "La preuve est renouvelée toutes les deux minutes. La console de direction, bloc « Verrou de poste », confirme que ce poste est reconnu."
        case "attente": return "La plateforme n’a pas encore confirmé cette clé."
        case "bloque": return "Ce poste a été fermé depuis la console de l’éditeur." + (motif.isEmpty ? "" : " Motif : " + motif + ".")
        case "autre-machine": return "Cette clé a déjà été activée ailleurs, sur un autre ordinateur ou dans Brave. Créez dans la console éditeur une clé de poste à part pour ce programme."
        case "inconnue": return "La plateforme ne reconnaît pas cette clé. Vérifiez qu’elle est copiée en entier, avec l’identifiant devant les deux-points : utilisez le bouton « Copier » de la console."
        case "illisible": return "Vérifiez la connexion, puis enregistrez de nouveau la clé."
        default: return "Collez la clé du poste pour ouvrir l’espace du cabinet."
        }
    }

    func teinte() -> NSColor {
        if etat == "reconnu" || etat == "cabinet" { return Couleurs.vert }
        return etat == "attente" ? Couleurs.eteint : Couleurs.rouge
    }
}

// ===========================================================================
//  LE CLASSEMENT DES TÉLÉCHARGEMENTS (même règle que le module Brave)
// ===========================================================================
enum Classement {
    /// Les caractères refusés dans un nom. 90 caractères au plus, extension gardée.
    static func nomSur(_ texte: String) -> String {
        var s = texte.replacingOccurrences(of: "[\\\\/:*?\"<>|]", with: "-", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while let c = s.last, c == "." || c == " " { s.removeLast() }
        if s.count > 90 {
            var ext = (s as NSString).pathExtension
            ext = ext.isEmpty || ext.count > 9 ? "" : "." + ext
            s = String(s.prefix(90 - ext.count))
            while let c = s.last, c == "." || c == " " { s.removeLast() }
            s += ext
        }
        return s
    }

    /// Quand la plateforme ne répond pas : la nature de la pièce d'après son numéro.
    static func repli(_ nom: String) -> String {
        func a(_ motif: String) -> Bool { nom.range(of: motif, options: [.regularExpression, .caseInsensitive]) != nil }
        if a("^FAC-\\d{4}-\\d{4}") { return "Factures" }
        if a("^REC-\\d{4}-\\d{4}") { return "Recus" }
        if a("^entretien-\\d{4}-\\d{2}") { return "Entretien" }
        if a("^etat-des-comptes") { return "Etats des comptes" }
        if a("contrat|DEM-\\d{4}-\\d{4}") { return "Contrats" }
        return "Autres"
    }

    /// Le dossier du client et la nature de la pièce, demandés à la plateforme
    /// avec la session du logiciel. Deux secondes et demie au plus, sinon nil.
    static func demander(_ store: WKHTTPCookieStore, adresse: String, fin: @escaping ([String]?) -> Void) {
        let espace = Poste.partage.espace
        guard let c = URLComponents(string: adresse), let hote = URL(string: espace)?.host else { fin(nil); return }
        var chemin = c.percentEncodedPath
        if let q = c.percentEncodedQuery { chemin += "?" + q }
        let permis = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        guard let url = URL(string: espace + "/api/admin/classement?u=" + (chemin.addingPercentEncoding(withAllowedCharacters: permis) ?? "")) else { fin(nil); return }
        store.getAllCookies { tous in
            let siens = tous.filter { k in
                let d = k.domain.hasPrefix(".") ? String(k.domain.dropFirst()) : k.domain
                return hote == d || hote.hasSuffix("." + d)
            }
            var req = URLRequest(url: url, timeoutInterval: 2.5)
            req.httpShouldHandleCookies = false
            for (cle, valeur) in HTTPCookie.requestHeaderFields(with: siens) { req.setValue(valeur, forHTTPHeaderField: cle) }
            URLSession.shared.dataTask(with: req) { data, reponse, _ in
                var r: [String]? = nil
                if (reponse as? HTTPURLResponse)?.statusCode == 200,
                   let d = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] {
                    r = [d["dossier"] as? String ?? "", d["categorie"] as? String ?? ""]
                }
                DispatchQueue.main.async { fin(r) }
            }.resume()
        }
    }

    /// « nom (1).pdf », « nom (2).pdf »… si le nom est déjà pris.
    static func unique(_ cible: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: cible.path) else { return cible }
        let dossier = cible.deletingLastPathComponent()
        let base = cible.deletingPathExtension().lastPathComponent
        let ext = cible.pathExtension.isEmpty ? "" : "." + cible.pathExtension
        var i = 1
        while true {
            let c = dossier.appendingPathComponent("\(base) (\(i))\(ext)")
            if !fm.fileExists(atPath: c.path) { return c }
            i += 1
        }
    }
}

// ===========================================================================
//  LA GARDE : les adresses qui imitent l'espace du cabinet (comme le module)
// ===========================================================================
enum Garde {
    static let officielles: Set<String> = ["servica.vercel.app"]
    static let deuxiemesNiveaux: Set<String> = [
        "co", "com", "net", "org", "gov", "gouv", "edu", "ac", "or", "go", "asso", "int",
        "qc", "on", "bc", "ab", "mb", "nb", "ns", "nl", "pe", "sk", "nt", "nu", "yk",
    ]

    static func nu(_ t: String) -> String {
        t.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    static func domaine(_ hote: String) -> String {
        let m = hote.lowercased().split(separator: ".").map(String.init)
        let n = m.count
        let double = (n >= 2 && m[n - 2] == "vercel" && m[n - 1] == "app")
            || (n >= 3 && m[n - 1].count == 2 && deuxiemesNiveaux.contains(m[n - 2]))
        return m.suffix(double ? 3 : 2).joined(separator: ".")
    }

    static func ressembleSansEtre(_ hote: String, _ hoteCabinet: String) -> Bool {
        let h = hote.lowercased()
        if officielles.contains(h) { return false }
        var mots = ["servica"]
        if !hoteCabinet.isEmpty {
            let d = domaine(hoteCabinet)
            if h == d || h.hasSuffix("." + d) { return false }
            // Un nom trop court (« abc ») ferait sonner l'alarme partout.
            let propre = nu(String(d.split(separator: ".").first ?? ""))
            if propre.count >= 5 { mots.append(propre) }
        }
        let n = nu(h)
        return mots.contains { n.contains($0) }
    }
}

// ===========================================================================
//  LA BANDE D'ALERTE : sous la barre d'adresse, jamais bloquante
// ===========================================================================
final class BandeAlerte: NSView {
    let texte = NSTextField(labelWithString: "")
    var fermer: (() -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Couleurs.alerteFond.cgColor
        layer?.masksToBounds = true
        let icone = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) ?? NSImage())
        icone.contentTintColor = Couleurs.rouge
        let bouton = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Fermer l’avertissement") ?? NSImage(),
                              target: nil, action: nil)
        bouton.isBordered = false
        bouton.contentTintColor = Couleurs.rouge
        bouton.toolTip = "Fermer l’avertissement"
        bouton.target = self
        bouton.action = #selector(clic(_:))
        texte.lineBreakMode = .byTruncatingTail
        texte.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let rangee = NSStackView(views: [icone, texte, bouton])
        rangee.orientation = .horizontal
        rangee.spacing = 10
        rangee.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rangee)
        NSLayoutConstraint.activate([
            rangee.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            rangee.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            rangee.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    func montrer(_ hote: String) {
        let m = NSMutableAttributedString(string: "Attention : ce n’est pas la plateforme du cabinet. ",
                                          attributes: [.font: NSFont.boldSystemFont(ofSize: 12.5), .foregroundColor: Couleurs.rouge])
        m.append(NSAttributedString(string: "L’adresse « \(hote) » ressemble à celle de l’espace du cabinet sans en être une. N’y saisissez aucun mot de passe.",
                                    attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: Couleurs.encre]))
        texte.attributedStringValue = m
        toolTip = m.string
    }

    @objc func clic(_ s: Any?) { fermer?() }
}

// ===========================================================================
//  UN ONGLET : une fenêtre de macOS, regroupée avec les autres en onglets
// ===========================================================================
final class Onglet: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    unowned let app: Application
    let epingle: Bool
    let vue: WKWebView
    let adresse = NSTextField()
    let retourB = Onglet.bouton("chevron.left", "Page précédente (Cmd+[)")
    let suivantB = Onglet.bouton("chevron.right", "Page suivante (Cmd+])")
    let rechargerB = Onglet.bouton("arrow.clockwise", "Recharger la page (Cmd+R)")
    let maisonB = Onglet.bouton("house", "Espace du cabinet (Cmd+Maj+H)")
    let posteB = NSButton(title: "", target: nil, action: nil)
    let bande = BandeAlerte()
    var hauteurBande: NSLayoutConstraint!
    var alerte: String?
    var avertis = Set<String>()
    var observations: [NSKeyValueObservation] = []
    var poses: [ObjectIdentifier: URL] = [:]
    // D'où partait la navigation en cours, et si le serveur l'a redirigée : les pièces de l'espace
    // passent par une adresse signée de Supabase, qui ne dit plus qu'elles viennent du cabinet.
    var depart: URL?
    var redirigee = false, enCours = false

    static func bouton(_ symbole: String, _ aide: String) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbole, accessibilityDescription: aide) ?? NSImage(), target: nil, action: nil)
        b.isBordered = false
        b.toolTip = aide
        b.contentTintColor = Couleurs.encre
        b.widthAnchor.constraint(equalToConstant: 28).isActive = true
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    init(app: Application, epingle: Bool, configuration: WKWebViewConfiguration) {
        self.app = app
        self.epingle = epingle
        vue = WKWebView(frame: .zero, configuration: configuration)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.tabbingMode = .preferred
        w.tabbingIdentifier = "servica-navigation"
        w.minSize = NSSize(width: 640, height: 420)
        w.title = Reglages.cabinet
        super.init(window: w)
        w.delegate = self
        construire(w)
        vue.navigationDelegate = self
        vue.uiDelegate = self
        vue.allowsBackForwardNavigationGestures = true
        observations = [
            vue.observe(\.title) { [weak self] _, _ in self?.majTitre() },
            vue.observe(\.url) { [weak self] _, _ in self?.majAdresse() },
            vue.observe(\.isLoading) { [weak self] _, _ in self?.majBoutons() },
            vue.observe(\.canGoBack) { [weak self] _, _ in self?.majBoutons() },
            vue.observe(\.canGoForward) { [weak self] _, _ in self?.majBoutons() },
        ]
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    private func construire(_ w: NSWindow) {
        let contenu = NSView()
        w.contentView = contenu
        for (b, action) in [(retourB, #selector(retour(_:))), (suivantB, #selector(suivant(_:))),
                            (rechargerB, #selector(recharger(_:))), (maisonB, #selector(maison(_:)))] {
            b.target = self
            b.action = action
        }
        adresse.placeholderString = "Rechercher sur Google ou saisir une adresse"
        adresse.bezelStyle = .roundedBezel
        adresse.isBezeled = true
        adresse.usesSingleLineMode = true
        adresse.lineBreakMode = .byTruncatingTail
        adresse.font = NSFont.systemFont(ofSize: 13)
        adresse.target = self
        adresse.action = #selector(aller(_:))
        adresse.cell?.sendsActionOnEndEditing = false
        adresse.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        posteB.bezelStyle = .rounded
        posteB.imagePosition = .imageLeading
        posteB.target = self
        posteB.action = #selector(reglerPoste(_:))
        let barre = NSStackView(views: [retourB, suivantB, rechargerB, maisonB, adresse, posteB])
        barre.orientation = .horizontal
        barre.spacing = 6
        barre.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        barre.wantsLayer = true
        barre.layer?.backgroundColor = Couleurs.pierre0.cgColor
        bande.fermer = { [weak self] in self?.alerte = nil; self?.majAlerte() }
        for v in [barre, bande, vue] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            contenu.addSubview(v)
        }
        let hb = bande.heightAnchor.constraint(equalToConstant: 0)
        hauteurBande = hb
        NSLayoutConstraint.activate([
            barre.topAnchor.constraint(equalTo: contenu.topAnchor),
            barre.leadingAnchor.constraint(equalTo: contenu.leadingAnchor),
            barre.trailingAnchor.constraint(equalTo: contenu.trailingAnchor),
            barre.heightAnchor.constraint(equalToConstant: 44),
            bande.topAnchor.constraint(equalTo: barre.bottomAnchor),
            bande.leadingAnchor.constraint(equalTo: contenu.leadingAnchor),
            bande.trailingAnchor.constraint(equalTo: contenu.trailingAnchor),
            hb,
            vue.topAnchor.constraint(equalTo: bande.bottomAnchor),
            vue.leadingAnchor.constraint(equalTo: contenu.leadingAnchor),
            vue.trailingAnchor.constraint(equalTo: contenu.trailingAnchor),
            vue.bottomAnchor.constraint(equalTo: contenu.bottomAnchor),
        ])
        bande.isHidden = true
        majPoste()
        majBoutons()
    }

    // ---- L'affichage ------------------------------------------------------

    private func titrePage() -> String {
        var t = (vue.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fin = " - " + Reglages.cabinet
        if t.hasSuffix(fin) { t = String(t.dropLast(fin.count)) }
        if t.isEmpty { t = vue.url?.host ?? "" }
        return t.isEmpty ? "Nouvel onglet" : t
    }

    func majTitre() {
        let t = titrePage()
        window?.title = t + " - " + Reglages.cabinet
        window?.tab.title = t
    }

    func majAdresse() {
        // On ne remplace pas ce que la personne est en train de taper.
        if let editeur = window?.firstResponder as? NSTextView, editeur.delegate === adresse { return }
        adresse.stringValue = vue.url?.absoluteString ?? ""
    }

    func majBoutons() {
        retourB.isEnabled = vue.canGoBack
        suivantB.isEnabled = vue.canGoForward
        rechargerB.image = NSImage(systemSymbolName: vue.isLoading ? "xmark" : "arrow.clockwise", accessibilityDescription: nil)
        rechargerB.toolTip = vue.isLoading ? "Arrêter le chargement" : "Recharger la page (Cmd+R)"
    }

    func majPoste() {
        let p = Poste.partage
        posteB.title = p.court()
        let teinte = p.teinte()
        posteB.image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in
            teinte.setFill()
            NSBezierPath(ovalIn: r).fill()
            return true
        }
        posteB.toolTip = p.long() + " Cliquez pour régler le poste."
    }

    func majAlerte() {
        if let h = alerte { bande.montrer(h) }
        bande.isHidden = alerte == nil
        hauteurBande.constant = alerte == nil ? 0 : 38
    }

    // ---- Les gestes (boutons, menus, raccourcis) --------------------------

    @objc func aller(_ s: Any?) {
        guard let u = Onglet.versAdresse(adresse.stringValue) else { return }
        vue.load(URLRequest(url: u))
        window?.makeFirstResponder(vue)
    }

    @objc func retour(_ s: Any?) { vue.goBack() }
    @objc func suivant(_ s: Any?) { vue.goForward() }
    @objc func recharger(_ s: Any?) { if vue.isLoading { vue.stopLoading() } else { vue.reload() } }

    @objc func maison(_ s: Any?) {
        guard let p = app.epingle else { return }
        if p === self, let u = URL(string: Poste.partage.espace + Reglages.tableau) { vue.load(URLRequest(url: u)) }
        else { p.window?.makeKeyAndOrderFront(nil) }
    }

    @objc func versAdresseBarre(_ s: Any?) {
        window?.makeFirstResponder(adresse)
        adresse.selectText(nil)
    }

    @objc func reglerPoste(_ s: Any?) { app.reglerPoste() }

    @objc func imprimer(_ s: Any?) {
        guard let w = window else { return }
        let op = vue.printOperation(with: NSPrintInfo.shared)
        op.view?.frame = vue.bounds
        op.runModal(for: w, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// Le bouton « + » de la barre d'onglets, et Cmd+T.
    override func newWindowForTab(_ sender: Any?) { app.ouvrirAccueil(depuis: self) }

    /// Une adresse si c'en est une, sinon une recherche Google.
    static func versAdresse(_ texte: String) -> URL? {
        let t = texte.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if let u = URL(string: t), let s = u.scheme?.lowercased(), s == "http" || s == "https", u.host != nil { return u }
        if t.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, let i = t.firstIndex(of: "."), i > t.startIndex,
           let u = URL(string: "https://" + t), let h = u.host, h.contains(".") { return u }
        let permis = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))
        return URL(string: Reglages.recherche + (t.addingPercentEncoding(withAllowedCharacters: permis) ?? ""))
    }

    // ---- La fenêtre -------------------------------------------------------

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard epingle, app.onglets.count > 1 else { return true }
        let a = NSAlert()
        a.messageText = "Fermer le logiciel ?"
        a.informativeText = "L’onglet de l’espace du cabinet ferme le logiciel. Les autres onglets se fermeront aussi."
        a.addButton(withTitle: "Fermer")
        a.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        return a.runModal() == .alertFirstButtonReturn
    }

    func windowWillClose(_ notification: Notification) {
        observations.removeAll()
        app.onglets.removeAll { $0 === self }
        if epingle { NSApp.terminate(nil) }
    }

    func windowDidBecomeKey(_ notification: Notification) { majPoste() }

    // ---- La navigation ----------------------------------------------------

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { decisionHandler(.download); return }
        guard let url = action.request.url, action.targetFrame?.isMainFrame ?? true else { decisionHandler(.allow); return }
        let schema = url.scheme?.lowercased() ?? ""
        if schema != "http" && schema != "https" {
            // mailto:, tel:… : à macOS. Les pages internes (about:, blob:, data:) restent ici.
            if ["about", "blob", "data"].contains(schema) { decisionHandler(.allow); return }
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        let poste = Poste.partage
        let origine = Poste.origine(url.absoluteString)
        // L'onglet du cabinet ne quitte jamais l'adresse du cabinet : un autre site part dans un nouvel onglet.
        // Une redirection partie de l'espace (une pièce) suit son cours : un téléchargement reste ici,
        // une page affichable est déplacée dans un nouvel onglet au moment de la réponse.
        let suiteDuCabinet = enCours && Poste.origine(depart?.absoluteString ?? "") == poste.espace
        if epingle && origine != poste.espace && !suiteDuCabinet {
            decisionHandler(.cancel)
            app.nouvelOnglet(url, parent: self)
            return
        }
        // La garde : une fois par onglet et par adresse, on avertit sans bloquer.
        if action.targetFrame?.isMainFrame ?? true, let hote = url.host?.lowercased() {
            if !Garde.ressembleSansEtre(hote, URL(string: poste.espace)?.host ?? "") { alerte = nil }
            else if avertis.insert(hote).inserted { alerte = hote }
            else if alerte != hote { alerte = nil }
            majAlerte()
        }
        if origine == poste.espace {
            poste.poserLaPreuve(app.temoins, declarer: false) { decisionHandler(.allow) }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor reponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let http = reponse.response as? HTTPURLResponse,
           let cd = http.value(forHTTPHeaderField: "Content-Disposition"), cd.lowercased().hasPrefix("attachment") {
            decisionHandler(.download)
            return
        }
        guard reponse.canShowMIMEType else { decisionHandler(.download); return }
        // Une page d'un autre site arrivée dans l'onglet du cabinet par redirection : nouvel onglet.
        if epingle, reponse.isForMainFrame, let u = reponse.response.url,
           ["http", "https"].contains(u.scheme?.lowercased() ?? ""), Poste.origine(u.absoluteString) != Poste.partage.espace {
            decisionHandler(.cancel)
            app.nouvelOnglet(u, parent: self)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        depart = webView.url
        redirigee = false
        enCours = true
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        redirigee = true
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        enCours = false
        redirigee = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        enCours = false
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // ---- Les téléchargements ----------------------------------------------

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let cle = ObjectIdentifier(download)
        var source = download.originalRequest?.url?.absoluteString ?? ""
        // Adresse signée de Supabase au bout d'une redirection partie de l'espace : c'est une pièce du cabinet.
        let espace = Poste.partage.espace
        if Poste.origine(source) != espace, redirigee, let d = depart?.absoluteString, Poste.origine(d) == espace { source = d }
        app.destination(source: source, nom: suggestedFilename) { [weak self] url in
            if let u = url { self?.poses[cle] = u }
            completionHandler(url)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        // La pile « Téléchargements » du Dock sautille, comme avec Safari.
        guard let u = poses.removeValue(forKey: ObjectIdentifier(download)) else { return }
        DistributedNotificationCenter.default().post(name: Notification.Name("com.apple.DownloadFileFinished"), object: u.path)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        poses.removeValue(forKey: ObjectIdentifier(download))
    }

    // ---- Les fenêtres demandées par les pages ------------------------------

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        app.nouvelOnglet(nil, parent: self, configuration: configuration).vue
    }

    func webViewDidClose(_ webView: WKWebView) { if !epingle { window?.close() } }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    /// Le choix de fichiers à envoyer (pièces justificatives, reçus…).
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.canChooseFiles = true
        guard let w = window else { completionHandler(p.runModal() == .OK ? p.urls : nil); return }
        p.beginSheetModal(for: w) { r in completionHandler(r == .OK ? p.urls : nil) }
    }
}

// ===========================================================================
//  LE MODE D'ESSAI : Diare-Avocat --verifier <dossier>
//  Rejoue les gestes du logiciel sans clé ni compte, et écrit rapport.txt.
//  Les images d'écran sont prises par le script qui l'a lancé : le programme
//  dépose un fichier « nom.demande » et attend « nom.png ».
// ===========================================================================
enum Verif {
    static let dossier: URL? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--verifier"), i + 1 < a.count else { return nil }
        return URL(fileURLWithPath: a[i + 1], isDirectory: true)
    }()
}

final class Verificateur {
    unowned let app: Application
    let dossier: URL
    var lignes: [String] = []

    init(app: Application, dossier: URL) {
        self.app = app
        self.dossier = dossier
    }

    func note(_ s: String) {
        lignes.append(s)
        try? (lignes.joined(separator: "\n") + "\n").write(to: dossier.appendingPathComponent("rapport.txt"), atomically: true, encoding: .utf8)
    }

    /// Attend qu'une condition soit vraie, au plus `delai` secondes, puis continue.
    func attendre(_ delai: TimeInterval, _ condition: @escaping () -> Bool, puis: @escaping (Bool) -> Void) {
        let fin = Date().addingTimeInterval(delai)
        func tour() {
            if condition() { puis(true); return }
            if Date() > fin { puis(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { tour() }
        }
        tour()
    }

    func capturer(_ nom: String, puis: @escaping () -> Void) {
        let fm = FileManager.default
        let demande = dossier.appendingPathComponent(nom + ".demande")
        let image = dossier.appendingPathComponent(nom + ".png")
        fm.createFile(atPath: demande.path, contents: nil)
        attendre(8, { fm.fileExists(atPath: image.path) && !fm.fileExists(atPath: demande.path) }) { _ in puis() }
    }

    func charge(_ o: Onglet) -> Bool { !o.vue.isLoading && o.vue.url != nil }
    func adr(_ o: Onglet?) -> String { o?.vue.url?.absoluteString ?? "-" }

    func demarrer() {
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        // Garde-fou : quoi qu'il arrive, le programme s'arrête.
        DispatchQueue.main.asyncAfter(deadline: .now() + 150) { self.note("fin : délai dépassé"); exit(1) }
        note("systeme : macOS " + ProcessInfo.processInfo.operatingSystemVersionString)
        regles()
        empreintes()
        espace()
    }

    func regles() {
        let cab = URL(string: Reglages.espaceParDefaut)?.host ?? ""
        var fautes: [String] = []
        func v(_ ok: Bool, _ cas: String) { if !ok { fautes.append(cas) } }
        v(!Garde.ressembleSansEtre("diare-avocat.vercel.app", cab), "l'espace lui-même")
        v(Garde.ressembleSansEtre("diareavocat.com", cab), "diareavocat.com")
        v(Garde.ressembleSansEtre("diare-avocat-connexion.net", cab), "diare-avocat-connexion.net")
        v(Garde.ressembleSansEtre("servica-connexion.com", cab), "servica-connexion.com")
        v(!Garde.ressembleSansEtre("servica.vercel.app", cab), "servica.vercel.app")
        v(!Garde.ressembleSansEtre("www.google.com", cab), "www.google.com")
        v(!Garde.ressembleSansEtre("rendezvous.lareference.ca", "espace.lareference.ca"), "sous-domaine du cabinet")
        v(Garde.ressembleSansEtre("la-reference.ca", "espace.lareference.ca"), "la-reference.ca")
        v(Garde.domaine("espace.moncabinet.qc.ca") == "moncabinet.qc.ca", "domaine .qc.ca")
        v(Classement.repli("FAC-2026-0001.pdf") == "Factures", "repli facture")
        v(Classement.repli("REC-2026-0002.pdf") == "Recus", "repli reçu")
        v(Classement.repli("entretien-2026-05.pdf") == "Entretien", "repli entretien")
        v(Classement.repli("etat-des-comptes-mai.pdf") == "Etats des comptes", "repli état des comptes")
        v(Classement.repli("DEM-2026-0001.pdf") == "Contrats", "repli contrat")
        v(Classement.repli("photo.jpg") == "Autres", "repli autres")
        v(Classement.nomSur("a/b:c*?.") == "a-b-c--", "nom sûr")
        let long = Classement.nomSur(String(repeating: "x", count: 120) + ".pdf")
        v(long.count == 90 && long.hasSuffix("x.pdf"), "nom long, extension gardée")
        v(Onglet.versAdresse("diare-avocat.vercel.app")?.absoluteString == "https://diare-avocat.vercel.app", "adresse sans https")
        v(Onglet.versAdresse("code civil art 1457")?.host == "www.google.com", "recherche Google")
        note("regles : " + (fautes.isEmpty ? "toutes justes" : "FAUSSES : " + fautes.joined(separator: ", ")))
    }

    /// Les valeurs attendues sont celles du serveur (node, createHmac), comme verifier-empreinte.mjs.
    func empreintes() {
        let cas = [
            ("cle-de-test-0123456789abcdef", "5966780.k3j9x0q2m8z1a7b4c6", "k-hTMqOWhxl2fB0J1g5S3_IhS-e1hjkh"),
            ("cle-de-test-0123456789abcdef", "5966780", "nHsBkSjFe_vozUGhkLB1sR55Ocn-T1B2"),
            ("clé accentuée €", "1.a", "lzrGX6TQjtXqW7qcNv5DBZxODoFDu1_2"),
        ]
        let ecarts = cas.filter { Poste.empreinte($0.0, $0.1) != $0.2 }.count
        note("empreinte : " + (ecarts == 0 ? "identique au serveur dans les 3 cas" : "\(ecarts) ÉCART(S)"))
    }

    func espace() {
        guard let p = app.epingle else { note("espace : pas d'onglet du cabinet"); terminer(); return }
        let hote = URL(string: Poste.partage.espace)?.host
        attendre(40, { self.charge(p) && p.vue.url?.host == hote }) { ok in
            self.note("espace : charge=\(ok) adresse=\(self.adr(p)) titre=\(p.vue.title ?? "-") poste=\(Poste.partage.etat)")
            self.note("verrou sans clé : " + ((p.vue.url?.path ?? "").hasPrefix("/poste") ? "l'espace refuse ce poste, comme attendu" : "pas de page /poste"))
            self.note("fenetre : titre=\(p.window?.title ?? "-") barre-d-onglets=\(p.window?.tabGroup?.isTabBarVisible ?? false)")
            self.capturer("1-espace") { self.ongletGoogle() }
        }
    }

    func ongletGoogle() {
        let avant = app.onglets.count
        app.ouvrirAccueil(depuis: app.epingle)
        guard let o = app.onglets.last, app.onglets.count > avant else { note("onglet google : pas de nouvel onglet"); lienEtranger(); return }
        attendre(30, { self.charge(o) }) { ok in
            self.note("onglet google : charge=\(ok) onglets=\(self.app.onglets.count) meme-fenetre=\(o.window?.tabbedWindows?.count ?? 0) adresse=\(self.adr(o)) titre=\(o.vue.title ?? "-")")
            self.capturer("2-google") {
                o.adresse.stringValue = "servica navigation essai"
                o.aller(nil)
                self.attendre(30, { self.charge(o) && o.vue.url?.path == "/search" }) { ok2 in
                    self.note("recherche depuis la barre d'adresse : \(ok2) adresse=\(self.adr(o))")
                    o.window?.close()
                    self.attendre(3, { !self.app.onglets.contains { $0 === o } }) { _ in
                        self.note("fermeture de l'onglet : onglets=\(self.app.onglets.count)")
                        self.lienEtranger()
                    }
                }
            }
        }
    }

    func lienEtranger() {
        guard let p = app.epingle else { terminer(); return }
        let avant = app.onglets.count
        p.vue.evaluateJavaScript("location.href = 'https://example.com/'; 1") { _, _ in }
        attendre(20, { self.app.onglets.count > avant && (self.app.onglets.last.map { self.charge($0) } ?? false) }) { ok in
            let n = ok ? self.app.onglets.last : nil
            self.note("autre site depuis l'onglet du cabinet : nouvel-onglet=\(ok) adresse=\(self.adr(n)) cabinet-reste-sur=\(self.adr(p))")
            n?.window?.close()
            self.attendre(3, { self.app.onglets.count == avant }) { _ in self.fenetreDemandee() }
        }
    }

    func fenetreDemandee() {
        guard let p = app.epingle else { terminer(); return }
        let avant = app.onglets.count
        p.vue.evaluateJavaScript("window.open('https://example.org/'); 1") { _, _ in }
        attendre(15, { self.app.onglets.count > avant }) { ok in
            self.note("fenetre demandee par la page (window.open) : nouvel-onglet=\(ok)")
            if ok { self.app.onglets.last?.window?.close() }
            self.attendre(3, { self.app.onglets.count == avant }) { _ in self.garde() }
        }
    }

    func garde() {
        let o = app.nouvelOnglet(URL(string: "https://diare-avocat-connexion.example/"), parent: app.epingle)
        attendre(10, { o.alerte != nil }) { ok in
            self.note("garde : bande-visible=\(ok && !o.bande.isHidden) hote=\(o.alerte ?? "-")")
            self.capturer("3-garde") {
                o.window?.close()
                self.attendre(3, { !self.app.onglets.contains { $0 === o } }) { _ in self.telechargement() }
            }
        }
    }

    func telechargement() {
        guard let p = app.epingle else { terminer(); return }
        let cible = dossier.appendingPathComponent("telechargements/Factures/FAC-2026-0001-essai.txt")
        let js = "(function(){var b=new Blob(['essai'],{type:'text/plain'});var a=document.createElement('a');a.href=URL.createObjectURL(b);a.download='FAC-2026-0001-essai.txt';document.body.appendChild(a);a.click();return 1;})()"
        p.vue.evaluateJavaScript(js) { _, _ in }
        attendre(15, { FileManager.default.fileExists(atPath: cible.path) }) { ok in
            self.note("telechargement : range-dans-Factures=\(ok)")
            self.redirection()
        }
    }

    /// La redirection, comme les pièces de l'espace (adresse signée de Supabase) : GitHub tient lieu
    /// d'espace et redirige vers un autre de ses sites qui donne le fichier ou la page.
    func redirection() {
        let poste = Poste.partage
        // Avec une clé, la preuve partirait vers GitHub : l'essai n'a lieu que sans clé.
        guard let p = app.epingle, poste.cle.isEmpty else { note("redirection : sautée (une clé est enregistrée)"); classementEnLigne(); return }
        let depot = "https://github.com/octocat/Hello-World"
        let vrai = poste.espace
        poste.espace = "https://github.com"
        let fichier = dossier.appendingPathComponent("telechargements/Autres/Hello-World-master.zip")
        let avant = app.onglets.count
        p.vue.load(URLRequest(url: URL(string: depot + "/archive/refs/heads/master.zip")!))
        attendre(30, { FileManager.default.fileExists(atPath: fichier.path) }) { ok in
            self.note("redirection depuis l'espace, fichier : range-comme-piece=\(ok) onglets=\(self.app.onglets.count) (avant \(avant))")
            p.vue.load(URLRequest(url: URL(string: depot + "/raw/master/README")!))
            self.attendre(25, { self.app.onglets.count > avant && (self.app.onglets.last.map { self.charge($0) } ?? false) }) { ok2 in
                let n = ok2 ? self.app.onglets.last : nil
                self.note("redirection depuis l'espace, page d'un autre site : nouvel-onglet=\(ok2) adresse=\(self.adr(n)) cabinet-reste-sur=\(self.adr(p))")
                self.capturer("3b-redirection") {
                    n?.window?.close()
                    poste.espace = vrai
                    self.classementEnLigne()
                }
            }
        }
    }

    func classementEnLigne() {
        Classement.demander(app.temoins, adresse: Poste.partage.espace + "/api/admin/fichiers?type=document&id=essai") { r in
            self.note("classement en ligne : " + (r == nil ? "pas de réponse, repli sur le nom (attendu sans session)" : "réponse \(r ?? [])"))
            self.terminer()
        }
    }

    func terminer() {
        note("fin : onglets=\(app.onglets.count)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
    }
}

// ===========================================================================
//  LE PROGRAMME
// ===========================================================================
final class Application: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
    var onglets: [Onglet] = []
    var epingle: Onglet? { onglets.first { $0.epingle } }
    let temoins = WKWebsiteDataStore.default().httpCookieStore
    var minuterie: Timer?
    var verificateur: Verificateur?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .aqua)
        construireMenu()
        let poste = Poste.partage
        poste.change = { [weak self] in self?.onglets.forEach { $0.majPoste() } }
        let o = nouvelOnglet(nil, epingle: true, parent: nil)
        if let w = o.window, let ecran = NSScreen.main {
            w.setFrame(ecran.visibleFrame, display: true)
            if !(w.tabGroup?.isTabBarVisible ?? false) { w.toggleTabBar(nil) }
        }
        poste.poserLaPreuve(temoins, declarer: true) {
            if let u = URL(string: poste.espace + Reglages.entree) { o.vue.load(URLRequest(url: u)) }
        }
        minuterie = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            Poste.partage.poserLaPreuve(self.temoins, declarer: true)
        }
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            Poste.partage.poserLaPreuve(self.temoins, declarer: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        if let d = Verif.dossier {
            verificateur = Verificateur(app: self, dossier: d)
            verificateur?.demarrer()
        } else if poste.cle.isEmpty { DispatchQueue.main.async { self.reglerPoste() } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func configuration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        // Les sites (Google en tête) reconnaissent ainsi le moteur de Safari.
        c.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15"
        // window.print() n'imprime rien dans ce moteur : on le relaie au menu Imprimer.
        c.userContentController.addUserScript(WKUserScript(
            source: "window.print = function () { window.webkit.messageHandlers.imprimer.postMessage(1); };",
            injectionTime: .atDocumentStart, forMainFrameOnly: false))
        c.userContentController.add(self, name: "imprimer")
        return c
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        onglets.first { $0.vue === message.webView }?.imprimer(nil)
    }

    @discardableResult
    func nouvelOnglet(_ url: URL?, epingle: Bool = false, parent: Onglet?, configuration: WKWebViewConfiguration? = nil) -> Onglet {
        let o = Onglet(app: self, epingle: epingle, configuration: configuration ?? self.configuration())
        let voisin = parent ?? onglets.last
        onglets.append(o)
        if let w = voisin?.window, let nw = o.window { w.addTabbedWindow(nw, ordered: .above) }
        else { o.window?.center() }
        o.window?.makeKeyAndOrderFront(nil)
        if let url = url { o.vue.load(URLRequest(url: url)) }
        return o
    }

    func ouvrirAccueil(depuis o: Onglet?) {
        let n = nouvelOnglet(URL(string: Reglages.accueil), parent: o)
        n.versAdresseBarre(nil)
    }

    /// Où poser le fichier. Ce qui vient de l'espace : Téléchargements/Clients/client/nature,
    /// comme le module Brave. Le reste va dans Téléchargements, ou à part si réglé.
    func destination(source: String, nom suggere: String, fin: @escaping (URL?) -> Void) {
        let poste = Poste.partage
        let blob = source.lowercased().hasPrefix("blob:")
        let reelle = blob ? String(source.dropFirst(5)) : source
        let duCabinet = !poste.espace.isEmpty && Poste.origine(reelle) == poste.espace
        let fm = FileManager.default
        let telechargements = Verif.dossier?.appendingPathComponent("telechargements") ?? fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var nom = Classement.nomSur(suggere)
        if nom.isEmpty { nom = "document" }
        func poser(_ dossier: URL, remplacer: Bool) {
            try? fm.createDirectory(at: dossier, withIntermediateDirectories: true)
            var cible = dossier.appendingPathComponent(nom)
            // Un fichier du même nom est remplacé, comme dans Brave (le moteur refuse d'écrire par-dessus).
            if remplacer { try? fm.removeItem(at: cible) } else { cible = Classement.unique(cible) }
            fin(cible)
        }
        if !duCabinet {
            poser(poste.ecarter ? telechargements.appendingPathComponent("Telechargements") : telechargements, remplacer: false)
            return
        }
        if !poste.classer { poser(telechargements, remplacer: false); return }
        let ranger: ([String]?) -> Void = { r in
            let nature = r.flatMap { $0[1].isEmpty ? nil : $0[1] } ?? Classement.repli(nom)
            let client = Classement.nomSur(r?[0] ?? "")
            var d = telechargements
            if !client.isEmpty { d = d.appendingPathComponent("Clients").appendingPathComponent(client) }
            poser(d.appendingPathComponent(Classement.nomSur(nature)), remplacer: true)
        }
        // Une adresse blob: ne désigne aucune pièce : on range d'après le nom.
        if blob { ranger(nil) } else { Classement.demander(temoins, adresse: reelle, fin: ranger) }
    }

    // ---- La fenêtre du poste ----------------------------------------------

    func reglerPoste() {
        let poste = Poste.partage
        let a = NSAlert()
        a.messageText = "Le poste de travail"
        a.informativeText = "Ce programme n’ouvre l’espace du cabinet que sur un poste déclaré. Collez ici une clé de poste créée dans la console éditeur, avec son bouton « Copier ». Une clé de poste déjà activée dans Brave ou sur un autre ordinateur ne marchera pas ici : créez-en une à part. Une clé de cabinet, sans deux-points, marche partout."
        a.addButton(withTitle: "Enregistrer")
        a.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        func titre(_ t: String) -> NSTextField {
            let l = NSTextField(labelWithString: t)
            l.font = NSFont.boldSystemFont(ofSize: 12)
            l.textColor = Couleurs.petrole800
            return l
        }
        let espace = NSTextField(string: poste.espace)
        let cle = NSSecureTextField()
        cle.placeholderString = poste.cle.isEmpty ? "identifiant:clé, ou clé de cabinet" : "Une clé est enregistrée. Laissez vide pour la garder."
        let classer = NSButton(checkboxWithTitle: "Ranger les documents de l’espace par client et par nature", target: nil, action: nil)
        classer.state = poste.classer ? .on : .off
        let ecarter = NSButton(checkboxWithTitle: "Mettre les autres téléchargements à part (dossier « Telechargements »)", target: nil, action: nil)
        ecarter.state = poste.ecarter ? .on : .off
        let etat = NSTextField(wrappingLabelWithString: "État actuel : " + poste.court() + ". " + poste.long())
        etat.textColor = Couleurs.gris
        let erreur = NSTextField(wrappingLabelWithString: "")
        erreur.textColor = Couleurs.rouge
        let pile = NSStackView(views: [titre("Adresse de l’espace du cabinet"), espace, titre("Clé du poste"), cle,
                                       titre("Les téléchargements"), classer, ecarter, etat, erreur])
        pile.orientation = .vertical
        pile.alignment = .leading
        pile.spacing = 6
        pile.setCustomSpacing(14, after: espace)
        pile.setCustomSpacing(14, after: cle)
        pile.setCustomSpacing(14, after: ecarter)
        for v in [espace, cle, etat, erreur] { v.widthAnchor.constraint(equalToConstant: 440).isActive = true }
        etat.preferredMaxLayoutWidth = 440
        erreur.preferredMaxLayoutWidth = 440
        erreur.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
        pile.setFrameSize(pile.fittingSize)
        a.accessoryView = pile
        a.window.initialFirstResponder = poste.cle.isEmpty ? cle : espace
        while true {
            guard a.runModal() == .alertFirstButtonReturn else { return }
            let o = Poste.origine(espace.stringValue)
            let k = cle.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if o.isEmpty { erreur.stringValue = "Adresse illisible. Elle commence par https://, par exemple " + Reglages.espaceParDefaut + "."; continue }
            if k.isEmpty && poste.cle.isEmpty { erreur.stringValue = "Collez la clé du poste."; continue }
            if k.rangeOfCharacter(from: .whitespacesAndNewlines) != nil { erreur.stringValue = "Une clé ne contient pas d’espace : recopiez-la avec le bouton « Copier » de la console."; continue }
            poste.enregistrer(espace: o, collee: k.isEmpty ? nil : k, classer: classer.state == .on, ecarter: ecarter.state == .on)
            break
        }
        guard let p = epingle else { return }
        poste.poserLaPreuve(temoins, declarer: true) {
            p.window?.makeKeyAndOrderFront(nil)
            if let u = URL(string: poste.espace + Reglages.entree) { p.vue.load(URLRequest(url: u)) }
        }
    }

    // ---- Les menus (sans eux, ni copier-coller ni raccourcis) --------------

    private func construireMenu() {
        let barre = NSMenu()
        func menu(_ titre: String, _ elements: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: titre)
            for e in elements { m.addItem(e) }
            let porteur = NSMenuItem(title: titre, action: nil, keyEquivalent: "")
            porteur.submenu = m
            barre.addItem(porteur)
            return m
        }
        func el(_ titre: String, _ action: Selector?, _ touche: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: titre, action: action, keyEquivalent: touche)
            i.keyEquivalentModifierMask = mods
            return i
        }
        _ = menu("Diaré Avocat", [
            el("Le poste de travail…", #selector(Onglet.reglerPoste(_:)), ","),
            .separator(),
            el("Masquer Diaré Avocat", #selector(NSApplication.hide(_:)), "h"),
            el("Masquer les autres", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            el("Quitter Diaré Avocat", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = menu("Fichier", [
            el("Nouvel onglet", #selector(NSResponder.newWindowForTab(_:)), "t"),
            el("Ouvrir une adresse", #selector(Onglet.versAdresseBarre(_:)), "l"),
            .separator(),
            el("Fermer l’onglet", #selector(NSWindow.performClose(_:)), "w"),
            .separator(),
            el("Imprimer…", #selector(Onglet.imprimer(_:)), "p"),
        ])
        _ = menu("Édition", [
            el("Annuler", Selector(("undo:")), "z"),
            el("Rétablir", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            el("Couper", #selector(NSText.cut(_:)), "x"),
            el("Copier", #selector(NSText.copy(_:)), "c"),
            el("Coller", #selector(NSText.paste(_:)), "v"),
            el("Tout sélectionner", #selector(NSText.selectAll(_:)), "a"),
        ])
        _ = menu("Présentation", [
            el("Recharger la page", #selector(Onglet.recharger(_:)), "r"),
            el("Espace du cabinet", #selector(Onglet.maison(_:)), "h", [.command, .shift]),
        ])
        _ = menu("Historique", [
            el("Page précédente", #selector(Onglet.retour(_:)), "["),
            el("Page suivante", #selector(Onglet.suivant(_:)), "]"),
        ])
        let fenetre = menu("Fenêtre", [
            el("Réduire", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        NSApp.mainMenu = barre
        // macOS y ajoute lui-même « Onglet suivant » (Ctrl+Tab) et la liste des onglets.
        NSApp.windowsMenu = fenetre
    }
}

let application = NSApplication.shared
let delegue = Application()
application.delegate = delegue
application.setActivationPolicy(.regular)
application.run()
