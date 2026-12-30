//
//  SettingsWindowController.swift
//  VoiceAction
//
//  La fenêtre unique de l'app (demande d'Alex, 02/12/2026) : une colonne de rubriques à gauche, la rubrique
//  choisie à droite. 100 % AppKit (SwiftUI interdit ici, bug dispatch gestes macOS 26).
//
//  Design (02/12 au soir, « un design propre ») : barre latérale au style du Mac avec le logo, lignes rangées
//  dans des cartes comme dans Réglages Système, états en pastilles de couleur, clair et sombre, fenêtre
//  redimensionnable. Couleurs du système partout ; les teintes des pastilles sont choisies pour rester lisibles.
//  « Bientôt » est réservé à ce qui n'existe nulle part (`NotYetBuilt`). Aucun réglage ne lève un refus des bras.
//

import AppKit
import LocalAuthentication

/// Vue dont l'origine est en haut : le contenu d'une zone défilante commence en haut.
private final class TopAlignedView: NSView {
    override var isFlipped: Bool { true }
}

/// Teintes des états, lisibles en clair comme en sombre (contraste d'au moins 4,5 sur leur pastille).
enum Palette {
    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }
    static let ok = dynamic(light: NSColor(srgbRed: 0.09, green: 0.42, blue: 0.19, alpha: 1), dark: NSColor(srgbRed: 0.35, green: 0.87, blue: 0.56, alpha: 1))
    static let warning = dynamic(light: NSColor(srgbRed: 0.54, green: 0.32, blue: 0.0, alpha: 1), dark: NSColor(srgbRed: 1.0, green: 0.69, blue: 0.25, alpha: 1))
    static let refused = dynamic(light: NSColor(srgbRed: 0.70, green: 0.15, blue: 0.12, alpha: 1), dark: NSColor(srgbRed: 1.0, green: 0.58, blue: 0.54, alpha: 1))
    static let quiet = dynamic(light: NSColor(srgbRed: 0.33, green: 0.35, blue: 0.37, alpha: 1), dark: NSColor(srgbRed: 0.68, green: 0.68, blue: 0.70, alpha: 1))
    static let card = dynamic(light: NSColor(white: 1, alpha: 1), dark: NSColor(white: 1, alpha: 0.06))
    static let cardBorder = dynamic(light: NSColor(white: 0, alpha: 0.09), dark: NSColor(white: 1, alpha: 0.10))
}

/// Pastille d'état : un mot sur un fond arrondi de sa propre teinte.
final class PillCell: NSTextFieldCell {
    static let padding = NSSize(width: 8, height: 2.5)
    override func cellSize(forBounds rect: NSRect) -> NSSize {
        var size = super.cellSize(forBounds: rect)
        size.width += Self.padding.width * 2
        size.height += Self.padding.height * 2
        return size
    }
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        super.drawingRect(forBounds: rect.insetBy(dx: Self.padding.width, dy: Self.padding.height))
    }
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard !stringValue.isEmpty else { return }
        (textColor ?? Palette.quiet).withAlphaComponent(0.15).setFill()
        NSBezierPath(roundedRect: cellFrame, xRadius: cellFrame.height / 2, yRadius: cellFrame.height / 2).fill()
        super.draw(withFrame: cellFrame, in: controlView)
    }
}

final class PillLabel: NSTextField {
    override class var cellClass: AnyClass? { get { PillCell.self } set {} }
    convenience init(text: String, color: NSColor) {
        self.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        alignment = .center
        font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        stringValue = text
        textColor = color
    }
    override var intrinsicContentSize: NSSize {
        cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 600, height: 40)) ?? super.intrinsicContentSize
    }
}

/// Carte : un groupe de lignes sur un fond arrondi, comme dans Réglages Système.
private final class CardView: NSView {
    let stack = NSStackView()
    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non supporté") }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        Palette.card.setFill()
        path.fill()
        Palette.cardBorder.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// Trait fin entre deux lignes d'une carte, en retrait à gauche.
private final class HairlineView: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 1) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 14, y: 0, width: max(0, bounds.width - 14), height: 1).fill()
    }
}

/// La petite fenêtre de fiche d'un contact : comment Alex l'appelle, puis ce qui sert à le joindre. Elle montre
/// en direct sous quels noms Ana le reconnaîtra. Un seul bouton enregistre ; rien n'est écrit avant. Elle ne
/// s'ouvre que depuis la rubrique Envois, à la main.
@MainActor
final class ContactSheetController: NSViewController, NSTextFieldDelegate {
    /// Début de la phrase rendue quand la liste est écrite mais pas la fiche : la fenêtre se ferme quand même.
    static let partialPrefix = "La liste est enregistrée"

    private let card: ContactCard
    private let isNew: Bool
    /// Les noms sous lesquels Ana reconnaîtrait cette fiche si elle était enregistrée telle quelle.
    private let forms: (ContactCard) -> [String]
    /// Rend la phrase à montrer si l'enregistrement est refusé, sinon nil.
    private let save: (ContactCard) -> String?
    let nameField = NSTextField(string: "")
    private(set) var fields: [ContactCard.Field: NSTextField] = [:]
    let message = NSTextField(wrappingLabelWithString: "")
    let recognition = NSTextField(wrappingLabelWithString: "")

    init(card: ContactCard, isNew: Bool, forms: @escaping (ContactCard) -> [String] = { _ in [] }, save: @escaping (ContactCard) -> String?) {
        self.card = card
        self.isNew = isNew
        self.forms = forms
        self.save = save
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non supporté") }

    override func loadView() {
        let width: CGFloat = 510
        let title = NSTextField(labelWithString: isNew ? "Nouveau contact autorisé" : "Fiche de « \(card.nom) »")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let intro = NSTextField(wrappingLabelWithString: "Écris d'abord comment tu l'appelles quand tu parles à Ana (« écris à Zoé Martin »). Ana reconnaîtra aussi son prénom, « prénom nom de famille » et son nom WhatsApp ou Telegram. Les accents et les majuscules ne comptent pas. Le reste est facultatif.")
        intro.font = NSFont.systemFont(ofSize: 11)
        intro.textColor = .secondaryLabelColor

        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = NSFont.systemFont(ofSize: 12)
            label.alignment = .right
            return label
        }
        nameField.stringValue = card.nom
        nameField.placeholderString = "comme tu le dis à Ana : Marie Curie"
        nameField.identifier = NSUserInterfaceItemIdentifier("fiche-nom")
        nameField.delegate = self
        var rows: [[NSView]] = [[label("Comment tu l'appelles"), nameField]]
        for field in ContactCard.Field.allCases {
            let input = NSTextField(string: card[field])
            input.placeholderString = field.placeholder
            input.identifier = NSUserInterfaceItemIdentifier("fiche-" + field.rawValue)
            input.delegate = self
            fields[field] = input
            rows.append([label(field.title), input])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 300
        grid.rowAlignment = .firstBaseline

        recognition.font = NSFont.systemFont(ofSize: 11)
        recognition.textColor = .secondaryLabelColor
        recognition.identifier = NSUserInterfaceItemIdentifier("fiche-facons")
        refreshRecognition()
        message.font = NSFont.systemFont(ofSize: 11)
        message.textColor = Palette.warning
        message.isHidden = true
        let reminder = NSTextField(wrappingLabelWithString: "Enregistrer une fiche ne fait rien partir.")
        reminder.font = NSFont.systemFont(ofSize: 11)
        reminder.textColor = .secondaryLabelColor

        let cancel = NSButton(title: "Annuler", target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        let confirm = NSButton(title: "Enregistrer", target: self, action: #selector(saveTapped))
        confirm.bezelStyle = .rounded
        confirm.keyEquivalent = "\r"
        confirm.identifier = NSUserInterfaceItemIdentifier("fiche-enregistrer")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [reminder, spacer, cancel, confirm])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [title, intro, grid, recognition, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            container.widthAnchor.constraint(equalToConstant: width),
            intro.widthAnchor.constraint(equalToConstant: width - 40),
            recognition.widthAnchor.constraint(equalToConstant: width - 40),
            message.widthAnchor.constraint(equalToConstant: width - 40),
            buttons.widthAnchor.constraint(equalToConstant: width - 40),
        ])
        view = container
    }

    /// Dès qu'on corrige un champ, la phrase d'erreur d'avant s'efface et les noms reconnus se remettent à jour.
    func controlTextDidChange(_ obj: Notification) {
        message.isHidden = true
        refreshRecognition()
    }

    /// Ce qu'Ana reconnaîtra si la fiche est enregistrée telle qu'elle est écrite : montré avant d'écrire quoi que ce soit.
    func refreshRecognition() {
        var typed = currentCard
        typed.nom = typed.nom.trimmingCharacters(in: .whitespaces)
        for field in ContactCard.Field.allCases { typed[field] = typed[field].trimmingCharacters(in: .whitespaces) }
        let names = typed.nom.isEmpty ? [] : forms(typed)
        recognition.stringValue = names.isEmpty ? "Ana reconnaîtra ce contact sous le nom écrit en premier."
                                                : "Ana reconnaîtra : " + names.joined(separator: " · ")
    }

    /// Ce qui est écrit dans la fenêtre en ce moment.
    var currentCard: ContactCard {
        var edited = card
        edited.nom = nameField.stringValue
        for (field, input) in fields { edited[field] = input.stringValue }
        return edited
    }

    @objc func saveTapped() {
        message.isHidden = true
        if let problem = save(currentCard) {
            message.stringValue = problem
            message.isHidden = false
            // la liste écrite sans la fiche : elle a changé, on ne garde pas la fenêtre ouverte sur une demi-vérité
            if problem.hasPrefix(Self.partialPrefix) { dismiss(nil) }
        } else {
            dismiss(nil)
        }
    }

    @objc func cancelTapped() { dismiss(nil) }
}

/// La petite fenêtre des comptes d'essai du banc (D32) : réglés ici seulement, au clavier. Aucun mot de passe.
@MainActor
final class TestAccountsSheetController: NSViewController {
    private let accounts: TestAccounts
    private let save: (TestAccounts) -> String?
    let nameField = NSTextField(string: "")
    let phoneField = NSTextField(string: "")
    let mailField = NSTextField(string: "")
    let browserPopup = NSPopUpButton()
    let message = NSTextField(wrappingLabelWithString: "")

    init(accounts: TestAccounts, save: @escaping (TestAccounts) -> String?) {
        self.accounts = accounts
        self.save = save
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non supporté") }

    override func loadView() {
        let width: CGFloat = 510
        let title = NSTextField(labelWithString: "Comptes d'essai du banc")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let intro = NSTextField(wrappingLabelWithString: "Pendant le banc que tu lances toi-même, un envoi vers ces comptes part sans te demander. Crée l'adresse mail et connecte-la toi-même dans le navigateur choisi : aucun mot de passe n'est rangé ici.")
        intro.font = NSFont.systemFont(ofSize: 11)
        intro.textColor = .secondaryLabelColor
        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = NSFont.systemFont(ofSize: 12)
            label.alignment = .right
            return label
        }
        nameField.stringValue = accounts.whatsappName
        nameField.placeholderString = "le nom affiché dans WhatsApp"
        phoneField.stringValue = accounts.whatsappPhone
        phoneField.placeholderString = "+33 6 12 34 56 78"
        mailField.stringValue = accounts.mailAddress
        mailField.placeholderString = "essai@example.net"
        for browser in TestAccounts.browsers {
            browserPopup.addItem(withTitle: browser.name)
            browserPopup.lastItem?.representedObject = browser.rawValue
        }
        browserPopup.selectItem(at: TestAccounts.browsers.firstIndex(of: accounts.browser) ?? 0)
        let grid = NSGridView(views: [[label("WhatsApp d'essai"), nameField], [label("Son numéro"), phoneField],
                                      [label("Mail d'essai"), mailField], [label("Connecté dans"), browserPopup]])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 300
        grid.rowAlignment = .firstBaseline
        message.font = NSFont.systemFont(ofSize: 11)
        message.textColor = Palette.warning
        message.isHidden = true
        let cancel = NSButton(title: "Annuler", target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        let confirm = NSButton(title: "Enregistrer", target: self, action: #selector(saveTapped))
        confirm.bezelStyle = .rounded
        confirm.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [spacer, cancel, confirm])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let stack = NSStackView(views: [title, intro, grid, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            container.widthAnchor.constraint(equalToConstant: width),
            intro.widthAnchor.constraint(equalToConstant: width - 40),
            message.widthAnchor.constraint(equalToConstant: width - 40),
            buttons.widthAnchor.constraint(equalToConstant: width - 40),
        ])
        view = container
    }

    var current: TestAccounts {
        TestAccounts(whatsappName: nameField.stringValue, whatsappPhone: phoneField.stringValue, mailAddress: mailField.stringValue,
                     mailBrowser: browserPopup.selectedItem?.representedObject as? String ?? SupportedApplication.safari.rawValue)
    }

    @objc func saveTapped() {
        if let problem = save(current) {
            message.stringValue = problem
            message.isHidden = false
        } else {
            dismiss(nil)
        }
    }

    @objc func cancelTapped() { dismiss(nil) }
}

@MainActor
final class SettingsWindowController: NSViewController {

    let engine: ActionEngineStore

    private(set) var section: SettingsSection = .home
    private let sidebar = NSStackView()
    private var sidebarButtons: [SettingsSection: NSButton] = [:]
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    let content = NSStackView()
    private var currentCard: CardView?
    /// Nombre de lignes affichées dans la rubrique courante (pour les tests).
    private(set) var displayedLineCount = 0
    /// Ce qui doit suivre l'état de l'app tant que la rubrique est affichée.
    var refreshers: [() -> Void] = []
    /// L'état d'Ana (nil : pas encore regardé). Regardé toutes les 3 s tant que la fenêtre est visible.
    private(set) var anaState: AnaCompanion.State?
    private var neighbourTimer: Timer?
    private var scrollView: NSScrollView?

    /// La liste des contacts autorisés d'Ana : lue et écrite ici seulement, à la main (voir AllowedContacts.swift).
    private let contactsStore: AllowedContactsStore
    /// La garde des gestes protégés (D30). Absente : la rubrique Envois montre les refus sans interrupteur.
    private let protectedGate: AppProtectedGate?
    private weak var contactMessage: NSTextField?

    /// Les comptes d'essai du banc (D32), réglés ici seulement.
    let testAccountsStore: TestAccountsStore
    /// L'apprentissage : cibles ajoutées et fiches (rubrique Apprentissage).
    let learningStore: LearningStore
    /// Les apps installées, lues une fois à l'ouverture de la rubrique.
    lazy var installedMacApps: [MacApp] = MacAppDirectory.installed()
    /// La phrase d'erreur de l'ajout d'une cible.
    weak var learningMessage: NSTextField?
    /// D33 : la liste des actions possibles par app et par site (rubrique Apprentissage).
    let actionListStore: ActionListStore
    /// D34 : confier l'exploration d'une app à Ana ; rend la phrase à montrer si c'est impossible. Remplaçable pour les tests.
    lazy var exploreWithAna: (MacApp) -> String = { [weak self] app in self?.engine.exploreWithAna(app) ?? "VoiceAction s'arrête." }

    init(engine: ActionEngineStore, contacts: AllowedContactsStore = AllowedContactsStore(), protectedGate: AppProtectedGate? = nil,
         testAccounts: TestAccountsStore = TestAccountsStore(), learning: LearningStore = LearningStore(),
         actions: ActionListStore = ActionListStore()) {
        self.engine = engine
        self.learningStore = learning
        self.actionListStore = actions
        self.testAccountsStore = testAccounts
        self.contactsStore = contacts
        self.protectedGate = protectedGate
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non supporté") }

    // MARK: Construction

    static let sidebarWidth: CGFloat = 208

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 580))

        // Barre latérale au style du Mac (translucide ; le Mac la rend pleine si « Réduire la transparence » est coché)
        let side = NSVisualEffectView()
        side.material = .sidebar
        side.blendingMode = .behindWindow
        side.state = .followsWindowActiveState
        side.translatesAutoresizingMaskIntoConstraints = false

        let logo = NSImageView()
        logo.image = Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.setAccessibilityElement(false)
        let name = NSTextField(labelWithString: "VoiceAction")
        name.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let small = NSTextField(labelWithString: "Version \(version)")
        small.font = NSFont.systemFont(ofSize: 10)
        small.textColor = .secondaryLabelColor
        let names = NSStackView(views: [name, small])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = 0
        let brand = NSStackView(views: [logo, names])
        brand.orientation = .horizontal
        brand.spacing = 8
        brand.translatesAutoresizingMaskIntoConstraints = false

        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 2
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        for item in SettingsSection.allCases {
            let button = NSButton(title: " " + item.title, target: self, action: #selector(sectionTapped(_:)))
            button.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.isBordered = false
            button.alignment = .left
            button.font = NSFont.systemFont(ofSize: 13)
            button.identifier = NSUserInterfaceItemIdentifier(item.rawValue)
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 28).isActive = true
            button.widthAnchor.constraint(equalToConstant: Self.sidebarWidth - 24).isActive = true
            sidebar.addArrangedSubview(button)
            sidebarButtons[item] = button
        }

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        subtitleLabel.font = NSFont.systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        let document = TopAlignedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        let scroll = NSScrollView()
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scrollView = scroll

        for view in [side, brand, sidebar, divider, titleLabel, subtitleLabel, scroll] { container.addSubview(view) }

        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: 720),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 480),

            side.topAnchor.constraint(equalTo: container.topAnchor),
            side.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            side.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            side.widthAnchor.constraint(equalToConstant: Self.sidebarWidth),

            // sous les trois boutons de la fenêtre (rouge, jaune, vert), qui restent à leur place
            brand.topAnchor.constraint(equalTo: container.topAnchor, constant: 44),
            brand.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            logo.widthAnchor.constraint(equalToConstant: 34),
            logo.heightAnchor.constraint(equalToConstant: 34),

            sidebar.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 16),
            sidebar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),

            divider.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            divider.topAnchor.constraint(equalTo: container.topAnchor),
            divider.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 30),
            titleLabel.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 24),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),

            scroll.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            content.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -16),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
        ])

        view = container
        show(.home)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if section == .sending { show(.sending) }   // la liste des contacts est relue à chaque ouverture
        checkNeighbours()
        neighbourTimer?.invalidate()
        neighbourTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkNeighbours() }
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        neighbourTimer?.invalidate()
        neighbourTimer = nil
    }

    /// Regarde, hors du fil principal, si Ana tourne (comme son Bouton) ; puis rafraîchit ce qui est affiché.
    func checkNeighbours() {
        Task.detached(priority: .utility) { [weak self] in
            let running = AnaCompanion.isRunning()
            // son cerveau et son écoute : leurs serveurs locaux (chef/reglages.py : 8191 et 8192)
            let brain = !AnaInside.listeners(ports: [8191]).isEmpty, hearing = !AnaInside.listeners(ports: [8192]).isEmpty
            await MainActor.run {
                guard let self else { return }
                self.anaState = AnaCompanion.currentState(running: running)
                let voice = VoiceService.shared, panel = CharacterPanel.shared
                self.applyHealth(AppHealth(voiceReady: voice.ready, voiceName: voice.chosenVoice, voiceProblem: voice.lastProblem,
                                           anaRunning: running, anaSupervised: AnaInside.shared.wanted, brain: brain, hearing: hearing,
                                           characterAvailable: panel.available, characterShown: panel.isShown,
                                           anaProblem: AnaInside.shared.lastCrash, anaStarting: AnaInside.shared.starting,
                                           anaMicro: running ? AnaInside.shared.micro : nil))
            }
        }
    }

    /// Le tableau de santé (Accueil) : retenu, puis affiché.
    private(set) var health = AppHealth()
    func applyHealth(_ value: AppHealth) {
        health = value
        refreshers.forEach { $0() }
    }

    @objc private func sectionTapped(_ sender: NSButton) {
        guard let item = SettingsSection(rawValue: sender.identifier?.rawValue ?? "") else { return }
        show(item)
    }

    /// Affiche une rubrique : reconstruit la partie droite.
    func show(_ item: SettingsSection) {
        section = item
        for (key, button) in sidebarButtons {
            let selected = key == item
            button.layer?.backgroundColor = selected ? NSColor.controlAccentColor.withAlphaComponent(0.20).cgColor : nil
            button.contentTintColor = selected ? .controlAccentColor : .secondaryLabelColor
        }
        titleLabel.stringValue = item.title
        subtitleLabel.stringValue = item.subtitle
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        currentCard = nil
        displayedLineCount = 0
        refreshers = []
        switch item {
        case .home: buildHome()
        case .commands: buildCommands()
        case .character: buildCharacter()
        case .voice: buildVoice()
        case .brain: buildBrain()
        case .memory: buildMemory()
        case .arms: buildArms()
        case .learning: buildLearning()
        case .sending: buildSending()
        case .modules: buildModules()
        case .journal: buildJournal()
        case .advanced: buildAdvanced()
        }
        refreshers.forEach { $0() }
    }

    /// Appelé à chaque changement d'état de l'app.
    func apply(engine: ActionEngineStore) {
        guard isViewLoaded, view.window?.isVisible == true else { return }
        refreshers.forEach { $0() }
    }

    // MARK: Briques

    /// Pastille d'état (le texte et la teinte peuvent changer ensuite).
    func tag(_ text: String, color: NSColor = Palette.quiet) -> NSTextField { PillLabel(text: text, color: color) }

    /// Réservé à ce qui n'existe pas encore (voir `NotYetBuilt`).
    private func soon() -> NSTextField { tag("Bientôt") }
    /// Marche aujourd'hui avec Ana ; seul le réglage n'est pas encore dans cette fenêtre.
    private func withAna() -> NSTextField { tag("Avec Ana", color: Palette.ok) }
    private func isRunning(_ bundle: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty }

    /// Commence une nouvelle carte, avec un petit titre au-dessus si on en donne un.
    func group(_ title: String? = nil) {
        if let last = content.arrangedSubviews.last { content.setCustomSpacing(18, after: last) }
        if let title {
            let header = NSTextField(labelWithString: title)
            header.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            header.textColor = .secondaryLabelColor
            content.addArrangedSubview(header)
            content.setCustomSpacing(6, after: header)
        }
        let card = CardView()
        content.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        currentCard = card
    }

    /// Pose une vue sur toute la largeur de la carte courante, avec ses marges.
    func addToCard(_ view: NSView) {
        if currentCard == nil { group() }
        guard let card = currentCard else { return }
        if !card.stack.arrangedSubviews.isEmpty {
            let line = HairlineView()
            card.stack.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: card.stack.widthAnchor).isActive = true
        }
        let holder = NSStackView(views: [view])
        holder.orientation = .horizontal
        holder.alignment = .centerY
        holder.distribution = .fill
        holder.edgeInsets = NSEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)
        card.stack.addArrangedSubview(holder)
        NSLayoutConstraint.activate([
            holder.widthAnchor.constraint(equalTo: card.stack.widthAnchor),
            view.topAnchor.constraint(greaterThanOrEqualTo: holder.topAnchor, constant: 12),
            view.bottomAnchor.constraint(lessThanOrEqualTo: holder.bottomAnchor, constant: -12),
        ])
        displayedLineCount += 1
    }

    @discardableResult
    func row(_ title: String, hint: String = "", accessory: NSView? = nil) -> NSTextField {
        if currentCard == nil { group() }
        let name = NSTextField(labelWithString: title)
        name.font = NSFont.systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingTail
        let detail = NSTextField(wrappingLabelWithString: hint)
        detail.font = NSFont.systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.isHidden = hint.isEmpty
        let texts = NSStackView(views: [name, detail])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let line = NSStackView(views: [texts])
        if let accessory {
            accessory.setContentHuggingPriority(.required, for: .horizontal)
            accessory.setContentCompressionResistancePriority(.required, for: .horizontal)
            // un groupe de contrôles (pastille + interrupteur, deux boutons) reste serré à droite, jamais étiré
            (accessory as? NSStackView)?.setHuggingPriority(.required, for: .horizontal)
            line.addArrangedSubview(accessory)
        }
        line.orientation = .horizontal
        line.alignment = .centerY
        line.distribution = .fill
        line.spacing = 14
        line.edgeInsets = NSEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)
        guard let card = currentCard else { return detail }
        if !card.stack.arrangedSubviews.isEmpty {
            let hairline = HairlineView()
            card.stack.addArrangedSubview(hairline)
            hairline.widthAnchor.constraint(equalTo: card.stack.widthAnchor).isActive = true
        }
        card.stack.addArrangedSubview(line)
        NSLayoutConstraint.activate([
            line.widthAnchor.constraint(equalTo: card.stack.widthAnchor),
            line.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            texts.topAnchor.constraint(greaterThanOrEqualTo: line.topAnchor, constant: 10),
            texts.bottomAnchor.constraint(lessThanOrEqualTo: line.bottomAnchor, constant: -10),
        ])
        displayedLineCount += 1
        return detail
    }

    /// Petite note sous la carte courante ; la ligne suivante ouvrira une nouvelle carte.
    func note(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        content.addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -8).isActive = true
        currentCard = nil
        displayedLineCount += 1
    }

    func button(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    func setHint(_ label: NSTextField, _ text: String) {
        if label.stringValue != text { label.stringValue = text }
        label.isHidden = text.isEmpty
    }

    private var installedApplications: [SupportedApplication] {
        SupportedApplication.allCases.filter { ApplicationInstallation.resolve($0) != nil }
    }

    // MARK: Accueil

    private func buildHome() {
        // Ana : son état, et le même bouton que sur le bureau (Démarrer / Arrêter)
        let logo = NSImageView()
        logo.image = Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.widthAnchor.constraint(equalToConstant: 52).isActive = true
        logo.heightAnchor.constraint(equalToConstant: 52).isActive = true
        logo.setAccessibilityElement(false)
        let sentence = NSTextField(labelWithString: "")
        sentence.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: "Voix, cerveau, mémoire et personnage, dans VoiceAction : elle démarre ici, sans fenêtre, et parle avec la voix de l'app.")
        detail.font = NSFont.systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        let texts = NSStackView(views: [sentence, detail])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let main = NSButton(title: "Démarrer Ana", target: self, action: #selector(anaTapped))
        main.bezelStyle = .rounded
        main.controlSize = .large
        main.identifier = NSUserInterfaceItemIdentifier("ana")
        let character = button("Afficher le personnage", #selector(characterTapped))
        character.identifier = NSUserInterfaceItemIdentifier("personnage")
        let actions = NSStackView(views: [main, character])
        actions.orientation = .vertical
        actions.alignment = .trailing
        actions.spacing = 6
        actions.setContentHuggingPriority(.required, for: .horizontal)
        actions.setContentCompressionResistancePriority(.required, for: .horizontal)
        let hero = NSStackView(views: [logo, texts, actions])
        hero.orientation = .horizontal
        hero.alignment = .centerY
        hero.spacing = 14
        group()
        addToCard(hero)
        refreshers.append { [weak self] in
            guard let self else { return }
            let state = self.anaState ?? AnaCompanion.currentState(running: false)
            sentence.stringValue = self.anaState == nil ? "Ana…" : AnaCompanion.sentence(state)
            sentence.textColor = state == .running ? Palette.ok : .labelColor
            main.title = AnaCompanion.buttonTitle(state) ?? "Démarrer Ana"
            main.isEnabled = state == .stopped || state == .running
            main.bezelColor = state == .stopped ? .controlAccentColor : nil
            let shown = AnaCompanion.characterShown
            character.title = shown ? "Cacher le personnage" : "Afficher le personnage"
            character.isEnabled = shown || AnaCompanion.characterAvailable
        }

        // le tableau de santé : chaque pièce de l'app unique, d'un coup d'œil (07/12)
        group("Santé")
        var healthTags: [String: NSTextField] = [:]
        var microSwitch: NSSwitch?
        for title in AppHealth.titles where title != "Personnage" || CharacterPanel.shared.available {
            let state = tag("…")
            state.identifier = NSUserInterfaceItemIdentifier("sante-" + title)
            if title == "Micro d'Ana" {
                // le bouton Micro de l'ancienne app du coin, repris ici
                let toggle = NSSwitch()
                toggle.controlSize = .small
                toggle.target = self
                toggle.action = #selector(anaMicroToggled(_:))
                toggle.identifier = NSUserInterfaceItemIdentifier("sante-micro-interrupteur")
                toggle.setAccessibilityLabel("Micro d'Ana")
                let side = NSStackView(views: [state, toggle])
                side.orientation = .horizontal
                side.spacing = 10
                row(title, hint: "Couper : elle n'entend plus rien ; rallumer ici", accessory: side)
                microSwitch = toggle
            } else {
                row(title, accessory: state)
            }
            healthTags[title] = state
        }
        refreshers.append { [weak self] in
            guard let self else { return }
            microSwitch?.isEnabled = self.health.anaRunning && self.health.anaMicro != nil
            microSwitch?.state = self.health.anaMicro == true ? .on : .off
            for line in self.health.lines {
                guard let state = healthTags[line.title] else { continue }
                state.stringValue = line.state
                state.textColor = switch line.level { case .ok: Palette.ok; case .quiet: Palette.quiet; case .warn: Palette.warning }
            }
        }

        // une app qui reste en marche : deux réglages, éteints au départ, qu'Alex seul allume (07/12)
        group("Au démarrage")
        let atLogin = startupSwitch("ouvrir-au-demarrage", label: "Ouvrir VoiceAction au démarrage du Mac", action: #selector(openAtLoginToggled(_:)))
        row("Ouvrir VoiceAction au démarrage du Mac", hint: "Après un redémarrage, l'app revient seule (sans fenêtre)", accessory: atLogin)
        let withApp = startupSwitch("ana-avec-app", label: "Démarrer Ana avec VoiceAction", action: #selector(anaWithAppToggled(_:)))
        row("Démarrer Ana avec VoiceAction", hint: "Quand l'app s'ouvre, Ana démarre ; si elle s'arrête d'elle-même, l'app la relance", accessory: withApp)
        refreshers.append {
            atLogin.state = StartupSettings.openAtLogin ? .on : .off
            withApp.state = StartupSettings.startAnaWithApp ? .on : .off
        }

        group("Aujourd'hui")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let installed = installedApplications.count
        row("Bras (VoiceAction)",
            hint: "Version \(version) · \(installed) app\(installed > 1 ? "s" : "") pilotable\(installed > 1 ? "s" : "") sur ce Mac, sur \(SupportedApplication.allCases.count) connues",
            accessory: button("Ouvrir les consignes", #selector(openControlPanel)))
        let gate = tag("")
        row("Porte pour les IA", hint: "Pour qu'une IA pilote les bras ; se règle dans Modules", accessory: gate)
        refreshers.append { [weak self] in
            guard let self else { return }
            gate.stringValue = self.engine.assistantConnected ? "Ouverte" : "Fermée"
            gate.textColor = self.engine.assistantConnected ? Palette.ok : Palette.quiet
        }
        row("Ce qu'Ana sait faire aujourd'hui",
            hint: "Musique, minuteurs, heure et calculs, ouvrir une app, agir dans une app ou sur un site, carnet, questions à Yukkai, travaux confiés à Claude, téléphone",
            accessory: withAna())

        group("Autorisations du Mac")
        let count = tag("")
        row("Accordées", hint: "Chaque geste demande seulement les droits dont il a besoin", accessory: count)
        refreshers.append { [weak self] in
            guard let self else { return }
            let granted = self.engine.permissions.grantedCount
            count.stringValue = "\(granted) sur \(AppPermission.allCases.count)"
            count.textColor = granted == AppPermission.allCases.count ? Palette.ok : Palette.warning
        }
        for permission in AppPermission.allCases {
            let grant = button("Autoriser", #selector(grantTapped(_:)))
            grant.identifier = NSUserInterfaceItemIdentifier(permission.rawValue)
            let granted = tag("Accordée", color: Palette.ok)
            let side = NSStackView(views: [granted, grant])
            side.orientation = .horizontal
            side.spacing = 8
            row(permission.title, accessory: side)
            refreshers.append { [weak self] in
                guard let self else { return }
                let ok = self.engine.permissions.isGranted(permission)
                granted.isHidden = !ok
                grant.isHidden = ok
            }
        }
    }

    @objc private func openControlPanel() { show(.commands) }

    @objc private func grantTapped(_ sender: NSButton) {
        guard let permission = AppPermission(rawValue: sender.identifier?.rawValue ?? "") else { return }
        engine.permissions.request(permission)
    }

    /// Le même geste que le Bouton Ana du bureau : démarrer si elle est arrêtée, arrêter si elle tourne.
    @objc func anaTapped() {
        switch anaState ?? AnaCompanion.currentState(running: AnaCompanion.isRunning()) {
        case .stopped:
            engine.appendLog(AnaCompanion.start() ? "Ana : démarrage demandé depuis l'app."
                                                  : "Ana : impossible d'ouvrir « Lancer Ana ».")
            anaState = AnaCompanion.currentState(running: false)
        case .running:
            engine.appendLog(AnaCompanion.stop() ? "Ana : arrêt demandé depuis l'app."
                                                 : "Ana : impossible de lancer « Arrêter Ana ».")
        case .starting, .notInstalled: break
        }
        refreshers.forEach { $0() }
        checkNeighbours()
    }

    @objc func characterTapped() {
        if AnaCompanion.characterShown { AnaCompanion.hideCharacter() } else { AnaCompanion.showCharacter() }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.refreshers.forEach { $0() }
        }
    }

    // MARK: Personnage

    private func buildCharacter() {
        let shown = tag("")
        let toggle = button("Afficher", #selector(characterTapped))
        let side = NSStackView(views: [shown, toggle])
        side.orientation = .horizontal
        side.spacing = 8
        row("Ana dans le coin", hint: "Le personnage sur le bureau ; sa place et sa taille dans le menu de VoiceAction (en haut de l'écran) : « Place du personnage »",
            accessory: side)
        refreshers.append {
            let on = AnaCompanion.characterShown
            shown.stringValue = on ? "À l'écran" : "Pas lancé"
            shown.textColor = on ? Palette.ok : Palette.quiet
            toggle.title = on ? "Cacher" : "Afficher"
            toggle.isEnabled = on || AnaCompanion.characterAvailable
        }
        group("Réglages du personnage")
        // le corps (09/12) : en entier ou en buste ; le même choix que « Place du personnage » dans le menu du haut
        let body = NSPopUpButton()
        body.identifier = NSUserInterfaceItemIdentifier("personnage-corps")
        body.setAccessibilityLabel("Corps du personnage")
        body.addItems(withTitles: CharacterSettings.Body.allCases.map(\.rawValue))
        body.target = self
        body.action = #selector(characterBodyChosen(_:))
        row("Corps", hint: "En entier, ou en buste (le visage plus grand, plus large que haut)", accessory: body)
        refreshers.append {
            let panel = CharacterPanel.shared
            body.isEnabled = panel.bustAvailable
            if body.titleOfSelectedItem != panel.body.rawValue { body.selectItem(withTitle: panel.body.rawValue) }
        }
        row("Visage", hint: "Le tien, sur ton Mac ; il n'est jamais publié (un visage neutre est à faire pour la version publique)", accessory: withAna())
        row("Place sur l'écran", hint: "On peut aussi le déplacer à la souris", accessory: withAna())
        row("Taille", accessory: withAna())
        row("Toujours visible", accessory: withAna())
        note(NotYetBuilt.withAnaNote)
    }

    @objc func characterBodyChosen(_ sender: NSPopUpButton) {
        guard let title = sender.titleOfSelectedItem, let chosen = CharacterSettings.Body(rawValue: title) else { return }
        CharacterPanel.shared.choose(body: chosen)
        sender.selectItem(withTitle: CharacterPanel.shared.body.rawValue)   // refusé (buste absent) : la liste revient
    }

    // MARK: Voix et micro

    private func buildVoice() {
        // 09/12 : plus de « Langue de la voix » ni de « Touche pour parler » (l'ancienne écoute de VoiceAction ; la touche
        // n'existait plus) : l'oreille de l'app est celle d'Ana.
        group("La voix d'Ana")
        row("Mot de réveil « Ana »", hint: "Lui parler sans appuyer sur une touche", accessory: withAna())
        // D38 : le catalogue de voix de Pocket TTS ; le choix vaut pour toute l'app, Ana comprise (elle parle par la même voix)
        let voices = NSPopUpButton()
        voices.identifier = NSUserInterfaceItemIdentifier("voice-catalogue")
        voices.setAccessibilityLabel("Voix d'Ana")
        voices.addItem(withTitle: VoiceService.shared.chosenVoice)
        voices.target = self
        voices.action = #selector(voiceChosen(_:))
        let listen = button("Écouter", #selector(voiceListen))
        listen.identifier = NSUserInterfaceItemIdentifier("voice-ecouter")
        let side = NSStackView(views: [voices, listen])
        side.orientation = .horizontal
        side.spacing = 8
        row("Voix d'Ana", hint: "Pocket TTS ; vaut pour tout ce que l'app et Ana disent", accessory: side)
        voicePopup = voices
        Task { @MainActor [weak self] in
            let names = await VoiceService.shared.voices()
            guard let self, !names.isEmpty else { return }
            self.fillVoices(names)
        }
        row("Micro", accessory: withAna())
        row("Sortie du son", accessory: withAna())
        row("Mots à bien entendre", accessory: withAna())
        row("Prononciations", accessory: withAna())
        note(NotYetBuilt.withAnaNote)
    }

    private(set) weak var voicePopup: NSPopUpButton?

    /// Remplit la liste avec le catalogue du service, la voix choisie sélectionnée.
    func fillVoices(_ names: [String]) {
        guard let popup = voicePopup else { return }
        let chosen = VoiceService.shared.chosenVoice
        popup.removeAllItems()
        popup.addItems(withTitles: names.contains(chosen) ? names : [chosen] + names)
        popup.selectItem(withTitle: chosen)
    }

    @objc func anaMicroToggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        Task { @MainActor [weak self] in
            _ = await AnaInside.shared.switchMicro(on)
            self?.checkNeighbours()
        }
    }

    @objc func voiceChosen(_ sender: NSPopUpButton) {
        guard let name = sender.titleOfSelectedItem else { return }
        Task { @MainActor [weak self] in
            let ok = await VoiceService.shared.setVoice(name)
            self?.engine.appendLog(ok ? "🔊 Voix choisie : \(name) (pour l'app et pour Ana)." : "🔇 Voix « \(name) » pas prise : la voix ne répond pas.")
            if !ok { sender.selectItem(withTitle: VoiceService.shared.chosenVoice) }
        }
    }

    @objc func voiceListen() {
        let name = VoiceService.shared.chosenVoice
        Task { @MainActor [weak self] in
            let ok = await VoiceService.shared.say("Bonjour, je suis Ana. Voici la voix \(name).", wait: false)
            if !ok { self?.engine.appendLog("🔇 Écouter : la voix ne répond pas.") }
        }
    }

    // MARK: Cerveau

    private func buildBrain() {
        let mode = NSPopUpButton()
        for (title, value) in [("VoiceAction seul", PilotMode.solo), ("Avec Claude ou Yukkai", PilotMode.assistant)] {
            mode.addItem(withTitle: title)
            mode.lastItem?.representedObject = value.rawValue
        }
        mode.target = self
        mode.action = #selector(pilotModeChanged(_:))
        row("Qui exécute une consigne dite à VoiceAction",
            hint: "« Avec Claude ou Yukkai » ouvre la porte pour les IA", accessory: mode)
        refreshers.append {
            let current = PilotMode.current.rawValue
            if let index = mode.itemArray.firstIndex(where: { $0.representedObject as? String == current }),
               mode.indexOfSelectedItem != index { mode.selectItem(at: index) }
        }
        group("Le cerveau d'Ana")
        row("Cerveau local", hint: "Qwen 4B, sur ce Mac, sans Internet", accessory: withAna())
        row("Autre cerveau", hint: "Changer de cerveau : un autre modèle local, Yukkai ou une autre IA", accessory: soon())
        row("Caractère d'Ana", hint: "Sa consigne, en texte simple", accessory: withAna())
        note(NotYetBuilt.withAnaNote)
        // 11/12 (première passe sur les réglages) : la vision dans le cloud, venue de Consignes
        buildCloudVision()
    }

    @objc private func pilotModeChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String, let mode = PilotMode(rawValue: raw) else { return }
        PilotMode.current = mode
        // le mode « avec IA » a besoin de la porte ; même règle que le menu du micro
        if mode == .assistant && !engine.assistantConnected { setGateway(open: true) }
    }

    // MARK: Mémoire

    private func buildMemory() {
        let summary = row("Mémoire des bras", hint: " ")
        refreshers.append { [weak self] in
            guard let self else { return }
            self.setHint(summary, self.engine.memorySummary)
        }
        note("Elle n'apprend que des gestes dont l'effet a été prouvé.")
        group("La mémoire d'Ana")
        row("Carnet d'Ana", hint: "À la voix : « Retiens que… ». Le lire et le corriger ici viendra", accessory: withAna())
        row("Fiches", hint: "Sites, apps, habitudes", accessory: withAna())
        row("Échanges gardés en tête", accessory: withAna())
        note(NotYetBuilt.withAnaNote)
    }

    // MARK: Bras

    private func buildArms() {
        group("Les apps que les bras savent piloter")
        for app in SupportedApplication.allCases {
            let installed = ApplicationInstallation.resolve(app) != nil
            row(app.name, accessory: tag(installed ? "Installée" : "Absente de ce Mac",
                                         color: installed ? Palette.ok : Palette.quiet))
        }
        row("Ajouter une app", hint: "Donner une app de plus aux bras ; Ana ouvre déjà n'importe quelle app et commande Spotify elle-même", accessory: soon())
        group("Réglages des bras")
        let auto = NSButton(checkboxWithTitle: "", target: self, action: #selector(autoToggled(_:)))
        row("Mode auto", hint: "Un geste déjà validé deux fois se refait sans redemander ; l'effet reste vérifié",
            accessory: auto)
        refreshers.append { [weak self] in
            guard let self else { return }
            auto.state = self.engine.autoConfirmEnabled ? .on : .off
        }
        let folder = row("Dossier de documents", hint: " ",
                         accessory: tag("Se choisit dans Consignes"))
        refreshers.append { [weak self] in
            guard let self else { return }
            self.setHint(folder, self.engine.documentFolder.label)
        }
    }

    @objc private func autoToggled(_ sender: NSButton) {
        engine.autoConfirmEnabled = sender.state == .on
        engine.appendLog(sender.state == .on
                         ? "⚡ mode auto activé — les actions déjà validées 2× s'exécutent sans confirmation"
                         : "🛑 mode auto désactivé — confirmation demandée à chaque action")
    }

    // MARK: Envois (lecture seule)

    private func buildSending() {
        if let gate = protectedGate {
            // D30 : quatre familles ont un interrupteur, éteint au départ ; payer et donner un accès n'en ont pas
            group("Gestes protégés : ce que tu rends possible, avec ton accord à chaque fois")
            var controls: [(ProtectedFamily, NSSwitch, NSTextField)] = []
            for shown in ProtectedActionCatalog.families {
                let hint = "Par exemple : " + shown.examples.joined(separator: ", ")
                guard let family = ProtectedFamily.allCases.first(where: { $0.title == shown.title }), family.switchable else {
                    row(shown.title, hint: hint, accessory: tag("Toujours refusé", color: Palette.refused))
                    continue
                }
                let state = tag("Refusé", color: Palette.refused)
                let toggle = NSSwitch()
                toggle.controlSize = .small
                toggle.target = self
                toggle.action = #selector(protectedSwitchToggled(_:))
                toggle.identifier = NSUserInterfaceItemIdentifier("interrupteur-" + family.rawValue)
                toggle.setAccessibilityLabel(shown.title)
                let side = NSStackView(views: [state, toggle])
                side.orientation = .horizontal
                side.spacing = 10
                row(shown.title, hint: hint, accessory: side)
                controls.append((family, toggle, state))
            }
            refreshers.append {
                let enabled = gate.enabledFamilies   // une seule lecture du trousseau pour les quatre lignes
                for (family, toggle, state) in controls {
                    let on = enabled.contains(family)
                    toggle.state = on ? .on : .off
                    state.stringValue = on ? "Ton accord à chaque geste" : "Refusé"
                    state.textColor = on ? Palette.warning : Palette.refused
                }
            }
            note(ProtectedActionCatalog.switchNote)
        } else {
            group("Ce que les bras refusent toujours")
            for family in ProtectedActionCatalog.families {
                row(family.title, hint: "Par exemple : " + family.examples.joined(separator: ", "),
                    accessory: tag("Refusé", color: Palette.refused))
            }
            note(ProtectedActionCatalog.footnote)
        }
        group("Ce qui peut sortir du Mac")
        let cloud = tag("")
        row("Vision par une IA dans le cloud", hint: "Éteinte au lancement ; s'autorise pour une session dans Cerveau",
            accessory: cloud)
        refreshers.append {
            let on = QwenVisionAccess.shared.enabled
            cloud.stringValue = on ? "Autorisée pour cette session" : "Éteinte"
            cloud.textColor = on ? Palette.warning : Palette.quiet
        }
        buildContacts()
        buildTestAccounts()
        buildShoppingTests()
    }

    // MARK: Tests d'achat (D40, 11/12/2026)
    private var identityFields: [(String, NSTextField)] = []
    private var identityStatus: NSTextField?

    /// L'identité d'essai (un faux nom, une adresse d'exemple ; jamais de carte) et le délai laissé pour dire « oui ».
    private func buildShoppingTests() {
        group("Achats et paiements : l'identité d'essai, ton « oui », le plafond")
        let identity = TestIdentity.load()
        identityFields = []
        let shown: [(String, String, String)] = [("prenom", "Prénom", identity.prenom), ("nom", "Nom", identity.nom), ("email", "E-mail", identity.email),
                                                 ("telephone", "Téléphone", identity.telephone), ("adresse", "Adresse", identity.adresse),
                                                 ("codePostal", "Code postal", identity.codePostal), ("ville", "Ville", identity.ville)]
        for (key, title, value) in shown {
            let field = NSTextField(string: value)
            field.identifier = NSUserInterfaceItemIdentifier("identite-essai-" + key)
            field.setAccessibilityLabel(title + " de l'identité d'essai")
            field.widthAnchor.constraint(equalToConstant: 240).isActive = true
            row(title, accessory: field)
            identityFields.append((key, field))
        }
        let save = NSButton(title: "Enregistrer l'identité", target: self, action: #selector(saveIdentityTapped))
        save.identifier = NSUserInterfaceItemIdentifier("identite-essai-enregistrer")
        let status = tag("", color: Palette.quiet)
        identityStatus = status
        let side = NSStackView(views: [status, save]); side.orientation = .horizontal; side.spacing = 10
        row("Ana s'en sert pour remplir un formulaire de commande", hint: "Jamais de carte, de code ni de mot de passe ; rien n'est jamais envoyé", accessory: side)
        let delay = NSPopUpButton(frame: .zero, pullsDown: false)
        for s in [15, 30, 45, 60, 90] { delay.addItem(withTitle: "\(s) s") }
        delay.selectItem(withTitle: "\(TestIdentity.yesDelaySeconds()) s")
        delay.identifier = NSUserInterfaceItemIdentifier("delai-oui")
        delay.target = self; delay.action = #selector(yesDelayChanged(_:))
        row("Temps pour dire « oui »", hint: "Après la question à voix haute (ajouter au panier, retirer, passer commande) ; un envoi garde 30 s", accessory: delay)
        // D41 (11/12) : le plafond par paiement et l'accord renforcé
        let ceiling = NSPopUpButton(frame: .zero, pullsDown: false)
        for e in GuardRules.PaymentCeiling.choices { ceiling.addItem(withTitle: e == 0 ? "Aucun paiement" : "\(e) €") }
        let current = GuardRules.PaymentCeiling.euros()
        ceiling.selectItem(withTitle: current == 0 ? "Aucun paiement" : "\(current) €")
        ceiling.identifier = NSUserInterfaceItemIdentifier("plafond-paiement")
        ceiling.target = self; ceiling.action = #selector(ceilingChanged(_:))
        row("Plafond par paiement", hint: "Au-dessus, Ana ne paie pas, même avec ton « oui » ; il faut aussi l'interrupteur « Payer ou acheter »", accessory: ceiling)
        let strong = NSSwitch()
        strong.controlSize = .small
        strong.state = StrongConsent.enabled() ? .on : .off
        strong.identifier = NSUserInterfaceItemIdentifier("accord-renforce")
        strong.target = self; strong.action = #selector(strongConsentToggled(_:))
        row("Accord renforcé", hint: "Ton empreinte en plus de ton « oui » pour payer, donner un accès, supprimer pour de bon", accessory: strong)
        note("Ana ne tape jamais une carte, un code ni un mot de passe : un paiement se fait avec ce qui est déjà enregistré sur le site, ou ce que tu tapes toi-même. Supprimer un compte reste refusé.")
    }

    @objc private func saveIdentityTapped() {
        var id = TestIdentity()
        for (key, field) in identityFields {
            let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            switch key {
            case "prenom": id.prenom = v
            case "nom": id.nom = v
            case "email": id.email = v
            case "telephone": id.telephone = v
            case "adresse": id.adresse = v
            case "codePostal": id.codePostal = v
            case "ville": id.ville = v
            default: break
            }
        }
        do {
            try id.save()
            identityStatus?.stringValue = "Enregistrée"; identityStatus?.textColor = Palette.ok
        } catch {
            identityStatus?.stringValue = id.problem ?? "Non enregistrée"; identityStatus?.textColor = Palette.refused
        }
    }

    @objc private func ceilingChanged(_ sender: NSPopUpButton) {
        let title = sender.titleOfSelectedItem ?? ""
        let euros = title == "Aucun paiement" ? 0 : (Int(title.split(separator: " ").first ?? "50") ?? 50)
        let store = GuardRules.PaymentCeiling.store
        var settings = store.read()
        let before = settings.ceiling
        settings.ceiling = euros
        // monter le plafond demande l'empreinte (ou le mot de passe du Mac) ; le baisser, non
        Task { @MainActor in
            let ok = euros <= before ? true : await Self.ownerConfirms("monter le plafond de paiement à \(euros) €")
            if !(ok && store.save(settings)) { sender.selectItem(withTitle: before == 0 ? "Aucun paiement" : "\(before) €") }
        }
    }

    @objc private func strongConsentToggled(_ sender: NSSwitch) {
        let store = GuardRules.PaymentCeiling.store
        var settings = store.read()
        let on = sender.state == .on
        settings.strong = on
        // retirer l'empreinte demande l'empreinte ; l'ajouter, non
        Task { @MainActor in
            let ok = on ? true : await Self.ownerConfirms("retirer l'empreinte des gestes lourds")
            if !(ok && store.save(settings)) { sender.state = on ? .off : .on }
        }
    }

    /// L'empreinte d'Alex (ou le mot de passe du Mac) pour assouplir une garde.
    static func ownerConfirms(_ why: String) async -> Bool {
        let context = LAContext()
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why)) == true
    }

    @objc private func yesDelayChanged(_ sender: NSPopUpButton) {
        let seconds = Int(sender.titleOfSelectedItem?.split(separator: " ").first ?? "30") ?? 30
        UserDefaults.standard.set(seconds, forKey: TestIdentity.delayKey)
    }

    /// Allumer demande l'empreinte d'Alex ; l'interrupteur montre ensuite l'état réel, pas le clic.
    private func startupSwitch(_ id: String, label: String, action: Selector) -> NSSwitch {
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.target = self
        toggle.action = action
        toggle.identifier = NSUserInterfaceItemIdentifier("demarrage-" + id)
        toggle.setAccessibilityLabel(label)
        return toggle
    }

    @objc func openAtLoginToggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        if let why = StartupSettings.setOpenAtLogin(on) {
            engine.appendLog("Au démarrage du Mac : \(why)")
        } else {
            engine.appendLog(on ? (StartupSettings.needsApproval
                                   ? "Au démarrage du Mac : à approuver dans Réglages du Mac > Général > Ouverture."
                                   : "VoiceAction s'ouvrira au démarrage du Mac.")
                                : "VoiceAction ne s'ouvrira plus au démarrage du Mac.")
        }
        sender.state = StartupSettings.openAtLogin ? .on : .off
    }

    @objc func anaWithAppToggled(_ sender: NSSwitch) {
        StartupSettings.startAnaWithApp = sender.state == .on
        engine.appendLog(StartupSettings.startAnaWithApp ? "Ana démarrera avec VoiceAction." : "Ana ne démarrera plus avec VoiceAction.")
    }

    @objc func protectedSwitchToggled(_ sender: NSSwitch) {
        guard let gate = protectedGate,
              let family = ProtectedFamily(rawValue: (sender.identifier?.rawValue ?? "").replacingOccurrences(of: "interrupteur-", with: "")) else { return }
        let wanted = sender.state == .on
        Task { @MainActor [weak self] in
            await gate.set(family, enabled: wanted)
            self?.refreshers.forEach { $0() }
        }
    }

    // MARK: Contacts autorisés (changés ici seulement, au clavier)

    static let contactsReminder = "Enregistrer un contact ne fait rien partir : aucun envoi n'est encore branché, et un envoi demandera toujours ta validation. "
        + "Cette liste se change ici, au clavier : jamais à la voix, jamais par une IA."

    private func buildContacts() {
        group("Contacts autorisés : à qui Ana a le droit d'écrire")
        let list: AllowedContacts
        do { list = try contactsStore.load() } catch {
            let missing = (error as? AllowedContactsStore.Failure) == .notInstalled
            row("Liste indisponible",
                hint: missing ? "Ana n'est pas installée sur ce Mac : sa liste n'existe pas." : "Le fichier de la liste est illisible : rien n'est changé.",
                accessory: tag(missing ? "Absente" : "Illisible", color: Palette.warning))
            note(Self.contactsReminder)
            return
        }
        if list.names.isEmpty {
            row("Personne pour l'instant", hint: "Tant que la liste est vide, Ana n'écrit à personne.")
        }
        // une ligne par personne : ses autres noms (prénom, nom WhatsApp…) sont rangés sous sa fiche, pas à côté
        for person in ContactDirectory.persons(list: list, cards: contactsStore.details.load()) {
            let edit = button("Modifier", #selector(editContactTapped(_:)))
            edit.identifier = NSUserInterfaceItemIdentifier("modifier-contact")
            edit.cell?.representedObject = person.name
            let remove = button("Retirer", #selector(removeContactTapped(_:)))
            remove.identifier = NSUserInterfaceItemIdentifier("retirer-contact")
            remove.cell?.representedObject = person.name
            let side = NSStackView(views: [edit, remove])
            side.orientation = .horizontal
            side.spacing = 8
            row(person.name, hint: Self.contactHint(person), accessory: side)
        }
        let explain = NSTextField(wrappingLabelWithString: "Une fiche par personne : comment tu l'appelles, puis ce qui sert à la joindre (mail, téléphone, WhatsApp, Telegram, Instagram).")
        explain.font = NSFont.systemFont(ofSize: 11)
        explain.textColor = .secondaryLabelColor
        explain.setContentHuggingPriority(.defaultLow, for: .horizontal)
        explain.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let add = button("Ajouter un contact…", #selector(addContactTapped))
        add.identifier = NSUserInterfaceItemIdentifier("ajouter-contact")
        add.setContentHuggingPriority(.required, for: .horizontal)
        add.setContentCompressionResistancePriority(.required, for: .horizontal)
        let message = NSTextField(wrappingLabelWithString: "")
        message.font = NSFont.systemFont(ofSize: 11)
        message.textColor = Palette.warning
        message.isHidden = true
        let line = NSStackView(views: [explain, add])
        line.orientation = .horizontal
        line.spacing = 12
        let block = NSStackView(views: [line, message])
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 6
        block.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addToCard(block)
        line.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
        contactMessage = message
        note(Self.contactsReminder)
    }

    /// Sous le nom d'une personne : les autres noms qu'Ana reconnaît, ceux qui manquent encore, puis ses coordonnées.
    nonisolated static func contactHint(_ person: ContactDirectory.Person) -> String {
        var lines: [String] = []
        if !person.recognized.isEmpty { lines.append("Ana reconnaît aussi : " + person.recognized.joined(separator: ", ")) }
        if !person.missing.isEmpty {
            lines.append("Pas encore reconnu : " + person.missing.joined(separator: ", ") + ". Ouvre « Modifier » puis « Enregistrer » pour les ajouter.")
        }
        let summary = person.card?.summary ?? ""
        lines.append(summary.isEmpty ? "Pas encore de coordonnées : « Modifier » pour ajouter son mail, son téléphone, son WhatsApp…" : summary)
        return lines.joined(separator: "\n")
    }

    private func sayAboutContacts(_ text: String) {
        contactMessage?.stringValue = text
        contactMessage?.isHidden = text.isEmpty
    }

    @objc func addContactTapped() { openContactSheet(for: nil) }

    @objc func editContactTapped(_ sender: NSButton) {
        guard let name = sender.cell?.representedObject as? String else { return }
        openContactSheet(for: name)
    }

    /// Fabrique la petite fenêtre de fiche : vide pour un nouveau contact, remplie pour un contact de la liste.
    func makeContactSheet(for name: String?) -> ContactSheetController {
        let key = name.map(AllowedContacts.key)
        let all = contactsStore.details.load()
        let card = all.first { AllowedContacts.key($0.nom) == key } ?? ContactCard(nom: name ?? "")
        let others = all.filter { AllowedContacts.key($0.nom) != key }
        let forms: (ContactCard) -> [String] = { typed in ContactDirectory.spokenForms(of: typed, among: others + [typed]) }
        return ContactSheetController(card: card, isNew: name == nil, forms: forms) { [weak self] edited in
            // « rien à dire » veut dire enregistré : ne jamais le confondre avec une fenêtre disparue
            guard let self else { return "La fenêtre principale a été fermée : rien n'est enregistré." }
            return self.saveContact(edited, replacing: name)
        }
    }

    @discardableResult
    func openContactSheet(for name: String?) -> ContactSheetController {
        let sheet = makeContactSheet(for: name)
        presentAsSheet(sheet)
        return sheet
    }

    /// Enregistre une fiche tapée à la main : nouvelle (`original` absent), ou à la place de celle qui s'appelait
    /// `original`. Toutes les façons de dire la personne entrent dans la liste d'Ana en même temps.
    /// Rend la phrase à montrer si quelque chose n'a pas été enregistré, sinon nil.
    func saveContact(_ card: ContactCard, replacing original: String?) -> String? {
        var card = card
        if let problem = card.normalize() { return problem }
        var list: AllowedContacts
        do { list = try contactsStore.load() } catch { return "La liste est illisible : rien n'est changé." }   // relue juste avant d'écrire
        var cards = contactsStore.details.load()
        switch ContactDirectory.save(card, replacing: original, list: &list, cards: &cards) {
        case .saved: break
        case .invalid(.empty): return "Écris d'abord comment tu l'appelles."
        case .invalid(.comment): return "Un nom ne peut pas commencer par #."
        case .invalid(.tooLong): return "Ce nom est trop long (\(AllowedContacts.maxLength) caractères au plus)."
        case .invalid(.noLetters): return "Ana ne sait comparer que les lettres de A à Z et les chiffres : ce nom n'en a aucun."
        case .invalid: return "Un seul nom, sur une seule ligne."
        case .taken: return "Ce nom désigne déjà quelqu'un de la liste : utilise « Modifier » sur sa ligne."
        case .gone: return "Ce contact n'est plus dans la liste."
        }
        do { try contactsStore.save(list) } catch { return "Je n'ai pas pu enregistrer : la liste n'a pas changé." }
        var problem: String?
        do { try contactsStore.details.save(cards) } catch {
            problem = ContactSheetController.partialPrefix + ", mais pas la fiche : rouvre-la avec « Modifier » et enregistre de nouveau."
        }
        // le journal ne note jamais les noms ni les coordonnées, seulement des nombres
        let count = "\(ContactDirectory.persons(list: list, cards: cards).count) au total, \(list.names.count) façons de les dire"
        engine.appendLog(original == nil ? "Contacts autorisés : une fiche ajoutée à la main (\(count)). Rien n'est envoyé."
                                         : "Contacts autorisés : une fiche modifiée à la main (\(count)).")
        rebuildKeepingScroll()
        if let problem { sayAboutContacts(problem) }
        return problem
    }

    @objc func removeContactTapped(_ sender: NSButton) {
        guard let name = sender.cell?.representedObject as? String, var list = try? contactsStore.load() else {
            sayAboutContacts("La liste est illisible : rien n'est changé.")
            return
        }
        // sa fiche part avec lui, et toutes les façons de le dire qu'elle avait écrites
        var cards = contactsStore.details.load()
        guard ContactDirectory.remove(name, list: &list, cards: &cards) else { rebuildKeepingScroll(); return }
        do { try contactsStore.save(list) } catch {
            sayAboutContacts("Je n'ai pas pu enregistrer : la liste n'a pas changé.")
            return
        }
        try? contactsStore.details.save(cards)
        engine.appendLog("Contacts autorisés : une fiche retirée à la main (\(ContactDirectory.persons(list: list, cards: cards).count) au total, \(list.names.count) façons de les dire).")
        rebuildKeepingScroll()
    }

    // MARK: Comptes d'essai du banc (D32 : réglés ici seulement, au clavier)

    static let testAccountsNote = "Le banc d'apprentissage se lance dans Avancé, quand tu le décides. Pendant lui, un envoi vers ces comptes part sans te demander ; "
        + "vers quelqu'un d'autre, il est refusé. Aucun mot de passe n'est rangé ici."

    private func buildTestAccounts() {
        group("Comptes d'essai du banc d'apprentissage")
        let accounts = testAccountsStore.load()
        let edit = button("Modifier…", #selector(editTestAccountsTapped))
        edit.identifier = NSUserInterfaceItemIdentifier("comptes-essai")
        row("WhatsApp d'essai", hint: accounts.hasWhatsApp ? "\(accounts.whatsappName) · \(accounts.whatsappPhone)"
                                                          : "Pas encore réglé : un deuxième numéro, ou un proche d'accord pour recevoir des essais.", accessory: edit)
        row("Mail d'essai", hint: accounts.hasMail ? "\(accounts.mailAddress) · connecté dans \(accounts.browser.name)"
                                                  : "Pas encore réglé : une adresse Gmail créée pour les essais, que tu connectes toi-même.")
        note(Self.testAccountsNote)
    }

    @objc func editTestAccountsTapped() { presentAsSheet(makeTestAccountsSheet()) }

    func makeTestAccountsSheet() -> TestAccountsSheetController {
        TestAccountsSheetController(accounts: testAccountsStore.load()) { [weak self] edited in
            guard let self else { return "La fenêtre principale a été fermée : rien n'est enregistré." }
            return self.saveTestAccounts(edited)
        }
    }

    /// Enregistre les comptes d'essai tapés à la main. Rend la phrase à montrer si rien n'a été enregistré, sinon nil.
    func saveTestAccounts(_ accounts: TestAccounts) -> String? {
        var accounts = accounts
        if let problem = accounts.normalize() { return problem }
        do { try testAccountsStore.save(accounts) } catch { return "Je n'ai pas pu enregistrer les comptes d'essai." }
        // le journal ne note ni nom, ni numéro, ni adresse
        engine.appendLog("Comptes d'essai du banc réglés à la main (WhatsApp : \(accounts.hasWhatsApp ? "oui" : "non"), mail : \(accounts.hasMail ? "oui" : "non")).")
        rebuildKeepingScroll()
        return nil
    }

    /// Reconstruit la rubrique sans faire remonter la page.
    private func rebuildKeepingScroll() {
        let origin = scrollView?.contentView.bounds.origin ?? .zero
        show(section)
        view.layoutSubtreeIfNeeded()
        if let scrollView {
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    // MARK: Modules

    private func buildModules() {
        group("Pour les IA qui pilotent les bras")
        let gate = NSButton(checkboxWithTitle: "", target: self, action: #selector(gatewayToggled(_:)))
        let status = row("Porte pour les IA", hint: " ", accessory: gate)
        refreshers.append { [weak self] in
            guard let self else { return }
            gate.state = self.engine.assistantConnected ? .on : .off
            self.setHint(status, self.engine.assistantConnected
                         ? "Ouverte : une IA sur ce Mac peut voir la fenêtre visée et demander un geste"
                         : "Fermée : aucune IA ne peut piloter les bras")
        }
        let copy = button("Copier la commande", #selector(copyClaudeCommand(_:)))
        copy.isEnabled = AssistantGateway.scriptURL() != nil
        row("Brancher Claude Code", hint: "À coller une fois dans le Terminal ; le programme est rangé dans l'app",
            accessory: copy)
        group("Branché aujourd'hui")
        let yukkai = tag("")
        let yukkaiHint = row("Yukkai", hint: " ", accessory: yukkai)
        refreshers.append { [weak self] in
            guard let self else { return }
            let installed = ApplicationInstallation.resolve(.yukkai) != nil
            yukkai.stringValue = YukkaiModule.label(installed: installed)
            yukkai.textColor = installed ? Palette.ok : Palette.quiet
            self.setHint(yukkaiHint, YukkaiModule.hint(installed: installed, running: self.isRunning(SupportedApplication.yukkai.bundleID)))
        }
        row("Téléphone", hint: "Validations et réponses sur ton téléphone, app « Ana »", accessory: withAna())
        row("Travaux confiés à Claude Code", hint: "Validés au téléphone, 40 minutes au plus", accessory: withAna())
        note(NotYetBuilt.withAnaNote)
        group("À venir")
        row("Echo Show", hint: "Écran et voix dans la maison ; l'appareil est reçu, pas encore préparé", accessory: soon())
    }

    @objc private func gatewayToggled(_ sender: NSButton) { setGateway(open: sender.state == .on) }

    /// Ouvre ou ferme la porte, et retient le choix pour le prochain lancement (comme le menu du micro).
    private func setGateway(open: Bool) {
        if open != engine.assistantConnected { engine.toggleAssistantConnection() }
        UserDefaults.standard.set(engine.assistantConnected, forKey: AppDelegate.aiBridgeKey)
        // porte refusée (déjà tenue ailleurs) : rien d'affiché ne change, la case doit quand même revenir
        refreshers.forEach { $0() }
    }

    @objc private func copyClaudeCommand(_ sender: NSButton) {
        guard let script = AssistantGateway.scriptURL() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AssistantGateway.claudeCommand(script: script), forType: .string)
        sender.title = "Copiée"
    }

    // MARK: Journal

    private func buildJournal() {
        row("Journal complet", hint: "Un fichier texte sur ce Mac, rien ne part ailleurs",
            accessory: button("Ouvrir le fichier", #selector(openLogFile)))
        let lines = NSTextField(wrappingLabelWithString: "")
        lines.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        lines.isSelectable = true
        lines.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        group("Depuis le lancement")
        addToCard(lines)
        note("Les lignes les plus récentes sont en bas.")
        refreshers.append { [weak self] in
            guard let self else { return }
            let text = self.engine.logLines.isEmpty ? "Rien pour l'instant." : self.engine.logLines.joined(separator: "\n")
            if lines.stringValue != text { lines.stringValue = text }
        }
    }

    @objc private func openLogFile() {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/VoiceAction/app.log")
        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Essai dans l'app lancée (`--reglages-essai`)

extension SettingsWindowController {
    private func controls<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        root.subviews.flatMap { ($0 as? T).map { [$0] } ?? controls(type, in: $0) }
    }

    private func pick(_ popup: NSPopUpButton, _ value: String) {
        guard let index = popup.itemArray.firstIndex(where: { $0.representedObject as? String == value }) else { return }
        popup.selectItem(at: index)
        if let action = popup.action { NSApp.sendAction(action, to: popup.target, from: popup) }
    }

    /// Parcourt la vraie fenêtre, ouverte à l'écran, en actionnant ses vrais boutons, cases et menus
    /// (par l'app elle-même, pas par la souris), et remet chaque réglage comme avant. Ne touche pas
    /// aux boutons « Autoriser » : ils ouvriraient des fenêtres du système.
    func runSelfCheck() async -> [String] {
        var report: [String] = []
        func note(_ ok: Bool, _ text: String) { report.append((ok ? "OK    " : "ÉCHEC ") + text) }
        func pause() async { try? await Task.sleep(for: .milliseconds(400)) }
        note(view.window?.isVisible == true, "la fenêtre unique est ouverte à l'écran")

        for item in SettingsSection.allCases {
            sidebarButtons[item]?.performClick(nil)
            await pause()
            note(section == item && titleLabel.stringValue == item.title && displayedLineCount >= 3,
                 "rubrique « \(item.title) » : affichée, \(displayedLineCount) lignes")

            switch item {
            case .home:
                let state = AnaCompanion.currentState(running: AnaCompanion.isRunning())
                let main = controls(NSButton.self, in: content).first { $0.identifier?.rawValue == "ana" }
                await pause(); await pause()   // le temps que l'état d'Ana soit lu
                note(main != nil && main?.title == (AnaCompanion.buttonTitle(state) ?? "Démarrer Ana"),
                     "accueil : bouton d'Ana présent, « \(main?.title ?? "?") » (état lu comme le Bouton Ana : \(AnaCompanion.sentence(state))) — pas cliqué")
                note(controls(NSButton.self, in: content).contains { $0.identifier?.rawValue == "personnage" }, "accueil : bouton du personnage présent — pas cliqué")
            case .commands:
                let buttons = controls(NSButton.self, in: content)
                let field = controls(NSTextField.self, in: content).first { $0.identifier?.rawValue == "consigne" }
                note(field?.isEditable == true, "consignes : le champ pour écrire est là")
                for (title, action) in [("Exécuter", #selector(submitTapped)), ("Arrêter l'action", #selector(stopTapped))] {
                    note(buttons.contains { $0.action == action && !$0.isHidden }, "consignes : bouton « \(title) » présent")
                }
                note(buttons.filter { $0.action == #selector(trialTapped(_:)) }.count == 9, "consignes : les neuf essais intégrés sont là, banc et exploration compris")
                guard let popup = controls(NSPopUpButton.self, in: content).first(where: { $0.identifier?.rawValue == "petit-panneau" }) else { note(false, "menu du petit panneau introuvable"); break }
                let before = HUDPlacement.current
                let other: HUDPlacement = before == .bottomRight ? .underMic : .bottomRight
                pick(popup, other.rawValue); await pause()
                note(HUDPlacement.current == other, "petit panneau : le menu change sa place (\(before.title) → \(other.title))")
                pick(popup, before.rawValue)
                note(HUDPlacement.current == before, "petit panneau : remis sur « \(before.title) »")
            case .voice:
                // 09/12 : plus de langue de l'ancienne écoute ; la rubrique montre la voix d'Ana (D38)
                note(controls(NSPopUpButton.self, in: content).contains { $0.identifier?.rawValue == "voice-catalogue" }, "voix : la liste des voix d'Ana est là")
            case .sending:
                func shown(_ text: String) -> Bool { controls(NSTextField.self, in: content).contains { $0.stringValue == text } }
                func names() -> [String] { (try? contactsStore.load().names) ?? [] }
                note(controls(NSButton.self, in: content).contains { $0.identifier?.rawValue == "ajouter-contact" }, "envois : le bouton « Ajouter un contact… » est là")
                note(shown(Self.contactsReminder), "envois : le rappel « enregistrer un contact ne fait rien partir » est affiché")
                // l'écriture n'est essayée que sur les fichiers d'essai, jamais sur la vraie liste
                guard contactsStore.url != AllowedContactsStore.defaultURL else { note(true, "envois : vraie liste affichée, aucune écriture essayée"); break }
                if let gate = protectedGate {
                    // interrupteurs d'essai (rangement à part, empreinte remplacée par un oui) : jamais ceux d'Alex
                    let switches = controls(NSSwitch.self, in: content)
                    note(switches.count == 4 && switches.allSatisfy { $0.state == .off }, "envois : quatre interrupteurs, tous éteints au départ")
                    note(controls(NSTextField.self, in: content).filter { $0.stringValue == "Toujours refusé" }.count == 2, "envois : payer et donner un accès sont « Toujours refusé », sans interrupteur")
                    if let send = switches.first(where: { $0.identifier?.rawValue == "interrupteur-send" }) {
                        send.performClick(nil); await pause(); await pause()
                        note(gate.enabledFamilies == [.send] && shown("Ton accord à chaque geste"), "envois : l'interrupteur « Envoyer ou publier » s'allume (après l'empreinte, ici remplacée) et le dit")
                        try? await Task.sleep(for: .seconds(2))   // le temps d'une capture des interrupteurs
                        // la petite fenêtre d'accord, avec une demande d'essai : montrée, puis refusée par l'essai
                        let sample = ProtectedGestureRequest(families: [.send], app: "Chrome", window: "Messagerie d'essai", control: "Envoyer",
                                                             recipient: "essai@example.com", text: "Bonjour,\n\nCeci est un message d'essai. Il ne part pas.\n\nÀ bientôt.")
                        let answer = Task { @MainActor in await gate.panel.ask(sample) }
                        await pause()
                        note(gate.panel.isShowing, "accord : la petite fenêtre s'ouvre et montre la demande en entier")
                        try? await Task.sleep(for: .seconds(2))   // le temps d'une capture de la fenêtre d'accord
                        gate.panel.refuseTapped()
                        let refused = await answer.value == false
                        note(refused && !gate.panel.isShowing, "accord : « Refuser » ferme la fenêtre et rend un refus")
                        send.performClick(nil); await pause()
                        note(gate.enabledFamilies.isEmpty, "envois : l'interrupteur s'éteint, tout est de nouveau refusé")
                    } else { note(false, "envois : interrupteur « Envoyer ou publier » introuvable") }
                }
                let before = names()
                let trial = "Contact d'essai"
                func persons() -> Int { controls(NSButton.self, in: content).filter { $0.identifier?.rawValue == "retirer-contact" }.count }
                func sheetShown() -> ContactSheetController? { presentedViewControllers?.compactMap { $0 as? ContactSheetController }.first }
                let personsBefore = persons()
                // comme Alex : la page est descendue jusqu'à la liste avant d'ajouter
                if let scrollView, let document = scrollView.documentView {
                    view.layoutSubtreeIfNeeded()
                    scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.frame.height - scrollView.contentView.bounds.height)))
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                }
                // la vraie petite fenêtre s'ouvre, les champs sont remplis comme au clavier, puis « Enregistrer »
                controls(NSButton.self, in: content).first { $0.identifier?.rawValue == "ajouter-contact" }?.performClick(nil)
                await pause()
                guard let sheet = sheetShown() else { note(false, "envois : la fenêtre de fiche ne s'est pas ouverte"); break }
                note(sheet.fields.count == ContactCard.Field.allCases.count, "envois : la fiche demande comment tu l'appelles, puis \(sheet.fields.count) coordonnées (prénom, nom de famille, mail, téléphone, WhatsApp, Telegram, Instagram)")
                sheet.nameField.stringValue = "  " + trial + " "
                sheet.fields[.mail]?.stringValue = "pas une adresse"
                sheet.saveTapped(); await pause()
                note(names() == before && !sheet.message.isHidden, "envois : une adresse mail fausse est refusée, rien n'est écrit (« \(sheet.message.stringValue.prefix(40))… »)")
                sheet.fields[.prenom]?.stringValue = "Hélène"
                sheet.fields[.famille]?.stringValue = "Essai"
                sheet.fields[.mail]?.stringValue = "essai@example.com"
                sheet.fields[.telephone]?.stringValue = "+33 6 00 00 00 00"
                sheet.fields[.whatsapp]?.stringValue = "Essai WhatsApp"
                sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))   // au clavier, chaque frappe le fait
                note(sheet.recognition.stringValue == "Ana reconnaîtra : Contact d'essai · Hélène Essai · Essai WhatsApp · Hélène",
                     "envois : avant d'enregistrer, la fiche montre sous quels noms Ana reconnaîtra la personne")
                try? await Task.sleep(for: .seconds(2))   // le temps d'une capture de la fiche pendant l'essai
                sheet.saveTapped(); await pause(); await pause()
                let forms = [trial, "Hélène Essai", "Essai WhatsApp", "Hélène"]
                note(names() == before + forms, "envois : la fiche entre dans la liste d'Ana sous toutes ses façons d'être dite (fichiers d'essai)")
                note((presentedViewControllers ?? []).isEmpty && sheet.message.isHidden, "envois : la petite fenêtre se ferme après l'enregistrement, sans message d'erreur")
                let card = contactsStore.details.card(for: trial)
                note(card?.mail == "essai@example.com" && card?.telephone == "+33 6 00 00 00 00" && card?.whatsapp == "Essai WhatsApp", "envois : ses coordonnées sont rangées avec elle")
                for file in [contactsStore.url, contactsStore.details.url] {
                    let rights = (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
                    note(rights == 0o600, "envois : \(file.lastPathComponent) reste lisible par toi seul (droits 600)")
                }
                let added = controls(NSTextField.self, in: content).first { $0.stringValue == trial }
                note((added?.visibleRect.height ?? 0) > 4 && persons() == personsBefore + 1
                        && shown("Ana reconnaît aussi : Hélène Essai, Essai WhatsApp, Hélène\nHélène Essai · essai@example.com · +33 6 00 00 00 00 · WhatsApp : Essai WhatsApp"),
                     "envois : une seule ligne pour la personne, avec ses autres noms et ses coordonnées, sans faire défiler")
                try? await Task.sleep(for: .seconds(2))   // le temps d'une capture de la liste pendant l'essai
                note(saveContact(ContactCard(nom: trial.uppercased()), replacing: nil) != nil && names() == before + forms, "envois : le même nom en majuscules est reconnu, pas ajouté deux fois")
                note(saveContact(ContactCard(nom: "HELENE"), replacing: nil) != nil && names() == before + forms, "envois : un nouveau contact ne peut pas prendre un nom qui désigne déjà quelqu'un, accents et majuscules mis à part (comme Ana compare)")
                // « Modifier » : on peut changer comment on l'appelle, l'ancien nom quitte la liste
                let renamed = "Essai renommé"
                controls(NSButton.self, in: content).first { $0.identifier?.rawValue == "modifier-contact" && ($0.cell?.representedObject as? String) == trial }?.performClick(nil)
                await pause()
                if let edit = sheetShown() {
                    note(edit.nameField.isEnabled && edit.nameField.stringValue == trial, "envois : « Modifier » rouvre la fiche, et « Comment tu l'appelles » peut être changé")
                    edit.nameField.stringValue = renamed
                    edit.saveTapped(); await pause(); await pause()
                    note(Set(names()) == Set(before + forms.dropFirst() + [renamed]) && !names().contains(trial) && persons() == personsBefore + 1,
                         "envois : le nouveau nom remplace l'ancien dans la liste, les autres façons de le dire restent")
                } else { note(false, "envois : « Modifier » n'a pas ouvert la fiche") }
                controls(NSButton.self, in: content).first { $0.identifier?.rawValue == "retirer-contact" && ($0.cell?.representedObject as? String) == renamed }?.performClick(nil)
                await pause()
                note(names() == before && contactsStore.details.card(for: renamed) == nil && persons() == personsBefore,
                     "envois : « Retirer » enlève la personne, sa fiche et toutes ses façons d'être dite ; la liste revient comme avant")
            case .arms:
                guard let box = controls(NSButton.self, in: content).first(where: { $0.action == #selector(autoToggled(_:)) }) else { note(false, "case du mode auto introuvable"); break }
                let before = engine.autoConfirmEnabled
                box.performClick(nil); await pause()
                note(engine.autoConfirmEnabled == !before, "mode auto : la case change le réglage")
                box.performClick(nil)
                note(engine.autoConfirmEnabled == before, "mode auto : remis comme avant")
            case .modules:
                let labels = controls(NSTextField.self, in: content).map(\.stringValue)
                note(labels.contains("Yukkai") && labels.contains(YukkaiModule.label(installed: ApplicationInstallation.resolve(.yukkai) != nil)),
                     "Yukkai : affiché avec son vrai état (« \(YukkaiModule.label(installed: ApplicationInstallation.resolve(.yukkai) != nil)) »), plus « Bientôt »")
                let buttons = controls(NSButton.self, in: content)
                if let gate = buttons.first(where: { $0.action == #selector(gatewayToggled(_:)) }) {
                    let before = engine.assistantConnected
                    gate.performClick(nil); await pause()
                    if engine.assistantConnected != before {
                        note(true, "porte pour les IA : la case l'ouvre")
                        gate.performClick(nil); await pause()
                        note(engine.assistantConnected == before, "porte pour les IA : la case la referme")
                    } else {
                        // une autre VoiceAction tient déjà la porte : le refus doit se voir, la case revenir
                        note(gate.state == .off, "porte pour les IA : déjà tenue par une autre VoiceAction, la case revient sur « fermée » (\(engine.assistantConnectionMessage))")
                    }
                } else { note(false, "case de la porte introuvable") }
                if let copy = buttons.first(where: { $0.action == #selector(copyClaudeCommand(_:)) }), let script = AssistantGateway.scriptURL() {
                    let saved = NSPasteboard.general.string(forType: .string)
                    copy.performClick(nil)
                    let copied = NSPasteboard.general.string(forType: .string)
                    note(copied == AssistantGateway.claudeCommand(script: script) && FileManager.default.fileExists(atPath: script.path),
                         "« Copier la commande » : la commande est dans le presse-papiers et son programme existe dans l'app")
                    NSPasteboard.general.clearContents()
                    if let saved { NSPasteboard.general.setString(saved, forType: .string) }
                } else { note(false, "bouton « Copier la commande » ou programme de la porte introuvable") }
            case .brain:
                guard let popup = controls(NSPopUpButton.self, in: content).first else { note(false, "menu du mode de pilotage introuvable"); break }
                note(popup.selectedItem?.representedObject as? String == PilotMode.current.rawValue, "mode de pilotage : le menu montre le réglage en cours")
            case .learning:
                let buttons = controls(NSButton.self, in: content)
                note(buttons.contains { $0.identifier?.rawValue == "campagne-lancer" } && buttons.contains { $0.identifier?.rawValue == "apprentissage-ajouter" },
                     "apprentissage : « Lancer » une campagne et « Ajouter » une cible sont là (pas lancés)")
                note(controls(NSPopUpButton.self, in: content).count >= 3, "apprentissage : choix de la catégorie, du nombre et de la catégorie d'ajout")
            case .journal:
                let text = controls(NSTextField.self, in: content).map(\.stringValue).joined(separator: "\n")
                note(text.contains("Autorisations au démarrage"), "journal : les lignes de l'app s'affichent")
            default: break
            }
        }
        return report
    }
}
