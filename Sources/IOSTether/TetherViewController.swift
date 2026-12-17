import UIKit
import Combine

final class TetherViewController: UIViewController {
    private let server = ProxyServer()
    private let keepAlive = BackgroundKeepAlive()
    private var cancellables = Set<AnyCancellable>()
    private var networkTimer: Timer?
    private var wifiIP: String?

    // Estado
    private let statusDot = UIView()
    private let statusLabel = UILabel()
    private let statusPortLabel = UILabel()
    private let wifiIPLabel = UILabel()
    private let statsStack = UIStackView()
    private let activeLabel = UILabel()
    private let totalLabel = UILabel()
    private let trafficLabel = UILabel()
    private let errorLabel = UILabel()

    // Control
    private let portField = UITextField()
    private var toggleButton: UIButton!
    private let autoStartSwitch = UISwitch()
    private let backgroundSwitch = UISwitch()

    // Instrucciones PC
    private var commandLabels: [String: UILabel] = [:]
    private var copyButtons: [String: UIButton] = [:]
    private let addressLabel = UILabel()
    private let wifiProxyRow = UIStackView()
    private let wifiProxyLabel = UILabel()
    private let interfacesFooterLabel = UILabel()

    private var port: UInt16 {
        UInt16(portField.text ?? "") ?? 1081
    }

    private var iproxyCommand: String {
        "iproxy \(port) \(port)"
    }

    private var testCommand: String {
        "curl --socks5-hostname 127.0.0.1:\(port) https://api.ipify.org"
    }

    private var gnomeCommands: String {
        """
        gsettings set org.gnome.system.proxy mode 'manual'
        gsettings set org.gnome.system.proxy.socks host '127.0.0.1'
        gsettings set org.gnome.system.proxy.socks port \(port)
        """
    }

    private var qrText: String {
        """
        IOSTether - Proxy SOCKS5
        1) iproxy \(port) \(port)
        2) Proxy SOCKS5: 127.0.0.1:\(port)
        3) Probar: \(testCommand)
        """
    }

    // MARK: - Ciclo de vida

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "IOSTether"
        view.backgroundColor = .systemGroupedBackground
        navigationController?.navigationBar.prefersLargeTitles = true

        portField.text = UserDefaults.standard.string(forKey: "port") ?? "1081"
        autoStartSwitch.isOn = UserDefaults.standard.bool(forKey: "autoStart")
        backgroundSwitch.isOn = UserDefaults.standard.bool(forKey: "backgroundKeepAlive")

        buildUI()
        bindServer()
        updateCommandLabels()
        refreshNetwork()
        refreshUI()

        networkTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.refreshNetwork()
        }

        if autoStartSwitch.isOn {
            toggleProxy()
        }
    }

    deinit {
        networkTimer?.invalidate()
    }

    // MARK: - Construcción de UI

    private func buildUI() {
        let scrollView = UIScrollView()
        scrollView.keyboardDismissMode = .interactive
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        let contentStack = UIStackView()
        contentStack.axis = .vertical
        contentStack.spacing = 20
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
        ])

        contentStack.addArrangedSubview(makeSection(title: "Estado", card: buildStatusCard()))
        contentStack.addArrangedSubview(makeSection(
            title: "Proxy SOCKS5",
            card: buildControlCard(),
            footer: interfacesFooterLabel
        ))
        contentStack.addArrangedSubview(makeSection(title: "En la PC (Linux)", card: buildPCCard(), footer: makeFooter(
            "Con el proxy SOCKS5 activo, la PC sale a internet a través de la Wi-Fi del iPhone. No hace falta sshuttle ni sudo."
        )))
        contentStack.addArrangedSubview(makeSection(
            title: "Segundo plano",
            card: buildBackgroundCard(),
            footer: makeFooter(
                "Reproduce un audio silencioso para que iOS no suspenda el proxy al bloquear el iPhone. Consume algo de batería; conviene mantener el iPhone conectado por USB."
            )
        ))
    }

    private func buildStatusCard() -> UIView {
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.layer.cornerRadius = 5
        statusDot.clipsToBounds = true
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 10),
            statusDot.heightAnchor.constraint(equalToConstant: 10),
        ])

        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.accessibilityIdentifier = "statusLabel"

        statusPortLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        statusPortLabel.textColor = .secondaryLabel

        let statusRow = UIStackView(arrangedSubviews: [statusDot, statusLabel, makeSpacer(), statusPortLabel])
        statusRow.axis = .horizontal
        statusRow.alignment = .center
        statusRow.spacing = 10

        wifiIPLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        wifiIPLabel.textAlignment = .right
        let ipRow = makeRow(makeLabel("IP Wi-Fi"), wifiIPLabel)

        statsStack.axis = .vertical
        statsStack.spacing = 10
        statsStack.addArrangedSubview(makeRow(makeLabel("Conexiones activas"), makeValueLabel(activeLabel)))
        statsStack.addArrangedSubview(makeRow(makeLabel("Total atendidas"), makeValueLabel(totalLabel)))
        statsStack.addArrangedSubview(makeRow(makeLabel("Tráfico ↑ / ↓"), makeValueLabel(trafficLabel, color: .secondaryLabel)))

        errorLabel.font = .preferredFont(forTextStyle: .footnote)
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true

        return makeCard(rows: [statusRow, ipRow, statsStack, errorLabel])
    }

    private func buildControlCard() -> UIView {
        portField.borderStyle = .roundedRect
        portField.keyboardType = .numberPad
        portField.textAlignment = .right
        portField.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        portField.translatesAutoresizingMaskIntoConstraints = false
        portField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        portField.addTarget(self, action: #selector(portChanged), for: .editingChanged)
        portField.accessibilityIdentifier = "portField"

        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Listo", style: .done, target: self, action: #selector(dismissKeyboard)),
        ]
        portField.inputAccessoryView = toolbar

        let portRow = makeRow(makeLabel("Puerto"), portField)

        var configuration = UIButton.Configuration.filled()
        configuration.title = "Iniciar proxy"
        configuration.image = UIImage(systemName: "play.circle.fill")
        configuration.imagePadding = 8
        configuration.cornerStyle = .large
        configuration.baseBackgroundColor = .systemBlue
        toggleButton = UIButton(configuration: configuration)
        toggleButton.addTarget(self, action: #selector(toggleProxy), for: .touchUpInside)
        toggleButton.accessibilityIdentifier = "toggleButton"

        autoStartSwitch.addTarget(self, action: #selector(autoStartChanged), for: .valueChanged)
        let autoStartRow = makeRow(makeLabel("Iniciar al abrir la app"), autoStartSwitch)

        return makeCard(rows: [portRow, toggleButton, autoStartRow])
    }

    private func buildPCCard() -> UIView {
        let iproxyBlock = makeCommandBlock(
            key: "iproxy",
            title: "1 · Túnel USB (déjalo corriendo en la PC)",
            command: iproxyCommand
        )
        let testBlock = makeCommandBlock(
            key: "test",
            title: "2 · Probar el proxy",
            command: testCommand
        )
        let gnomeBlock = makeCommandBlock(
            key: "gnome",
            title: "3 · Proxy SOCKS5 del sistema (GNOME)",
            command: gnomeCommands
        )

        addressLabel.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        addressLabel.textAlignment = .right
        addressLabel.textColor = .secondaryLabel
        let addressRow = makeRow(makeLabel("Dirección del proxy"), addressLabel)

        wifiProxyLabel.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        wifiProxyLabel.textAlignment = .right
        wifiProxyLabel.textColor = .secondaryLabel
        wifiProxyRow.axis = .horizontal
        wifiProxyRow.alignment = .center
        wifiProxyRow.spacing = 8
        wifiProxyRow.addArrangedSubview(makeLabel("Por Wi-Fi (sin USB)"))
        wifiProxyRow.addArrangedSubview(makeSpacer())
        wifiProxyRow.addArrangedSubview(wifiProxyLabel)

        var qrConfiguration = UIButton.Configuration.tinted()
        qrConfiguration.title = "Mostrar QR con los comandos"
        qrConfiguration.image = UIImage(systemName: "qrcode")
        qrConfiguration.imagePadding = 8
        qrConfiguration.cornerStyle = .large
        let qrButton = UIButton(configuration: qrConfiguration)
        qrButton.addTarget(self, action: #selector(showQR), for: .touchUpInside)

        return makeCard(rows: [iproxyBlock, testBlock, gnomeBlock, addressRow, wifiProxyRow, qrButton])
    }

    private func buildBackgroundCard() -> UIView {
        backgroundSwitch.addTarget(self, action: #selector(backgroundChanged), for: .valueChanged)
        return makeCard(rows: [makeRow(makeLabel("Mantener activo en segundo plano"), backgroundSwitch)])
    }

    private func makeCommandBlock(key: String, title: String, command: String) -> UIView {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .caption1)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .secondaryLabel
        titleLabel.numberOfLines = 0

        let commandLabel = UILabel()
        commandLabel.text = command
        commandLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        commandLabel.numberOfLines = 0
        commandLabel.textColor = .label
        commandLabels[key] = commandLabel

        let copyButton = UIButton(type: .system)
        copyButton.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        copyButton.tintColor = .systemBlue
        copyButton.accessibilityIdentifier = "copy_\(key)"
        copyButton.addAction(UIAction { [weak self] _ in
            self?.copyCommand(key)
        }, for: .touchUpInside)
        copyButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            copyButton.widthAnchor.constraint(equalToConstant: 32),
            copyButton.heightAnchor.constraint(equalToConstant: 32),
        ])
        copyButtons[key] = copyButton

        let row = UIStackView(arrangedSubviews: [commandLabel, copyButton])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 8

        let block = UIStackView(arrangedSubviews: [titleLabel, row])
        block.axis = .vertical
        block.spacing = 4
        return block
    }

    private func makeSection(title: String, card: UIView, footer: UILabel? = nil) -> UIStackView {
        let header = UILabel()
        header.text = title.uppercased()
        header.font = .preferredFont(forTextStyle: .footnote)
        header.adjustsFontForContentSizeCategory = true
        header.textColor = .secondaryLabel

        let stack = UIStackView(arrangedSubviews: [header, card])
        stack.axis = .vertical
        stack.spacing = 6
        if let footer {
            stack.addArrangedSubview(footer)
            stack.setCustomSpacing(6, after: card)
        }
        return stack
    }

    private func makeFooter(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }

    private func makeCard(rows: [UIView]) -> UIView {
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let card = UIView()
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 12
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        return card
    }

    private func makeRow(_ left: UIView, _ right: UIView) -> UIStackView {
        let row = UIStackView(arrangedSubviews: [left, makeSpacer(), right])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        return row
    }

    private func makeSpacer() -> UIView {
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return spacer
    }

    private func makeLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        return label
    }

    private func makeValueLabel(_ target: UILabel, color: UIColor = .label) -> UILabel {
        target.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        target.textAlignment = .right
        target.textColor = color
        return target
    }

    // MARK: - Lógica

    private func bindServer() {
        server.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.refreshUI()
                }
            }
            .store(in: &cancellables)
    }

    private func refreshUI() {
        let running = server.isRunning

        statusDot.backgroundColor = running ? .systemGreen : .systemGray3
        statusLabel.text = running ? "Proxy SOCKS5 activo" : "Proxy detenido"
        statusPortLabel.text = running ? ":\(port)" : ""
        statusPortLabel.isHidden = !running

        activeLabel.text = "\(server.activeConnections)"
        totalLabel.text = "\(server.totalConnections)"
        trafficLabel.text = "\(Self.formatBytes(server.bytesUp)) / \(Self.formatBytes(server.bytesDown))"
        statsStack.isHidden = !running

        if let error = server.lastError {
            errorLabel.text = error
            errorLabel.isHidden = false
        } else {
            errorLabel.isHidden = true
        }

        portField.isEnabled = !running
        portField.textColor = running ? .secondaryLabel : .label

        var configuration = toggleButton.configuration ?? UIButton.Configuration.filled()
        configuration.title = running ? "Detener proxy" : "Iniciar proxy"
        configuration.image = UIImage(systemName: running ? "stop.circle.fill" : "play.circle.fill")
        configuration.baseBackgroundColor = running ? .systemRed : .systemBlue
        toggleButton.configuration = configuration
    }

    private func updateCommandLabels() {
        commandLabels["iproxy"]?.text = iproxyCommand
        commandLabels["test"]?.text = testCommand
        commandLabels["gnome"]?.text = gnomeCommands
        addressLabel.text = "127.0.0.1:\(port)"
        updateWifiProxyLabel()
    }

    private func refreshNetwork() {
        wifiIP = NetworkInfo.wifiIPv4()
        wifiIPLabel.text = wifiIP ?? "sin conexión"
        wifiIPLabel.textColor = wifiIP == nil ? .secondaryLabel : .label
        updateWifiProxyLabel()
        interfacesFooterLabel.text = "Escucha en todas las interfaces del iPhone: localhost para el túnel USB y \(wifiIP ?? "la IP Wi-Fi") para la red local."
    }

    private func updateWifiProxyLabel() {
        if let ip = wifiIP {
            wifiProxyRow.isHidden = false
            wifiProxyLabel.text = "\(ip):\(port)"
        } else {
            wifiProxyRow.isHidden = true
        }
    }

    private func copyCommand(_ key: String) {
        let command: String
        switch key {
        case "iproxy":
            command = iproxyCommand
        case "test":
            command = testCommand
        default:
            command = gnomeCommands
        }
        UIPasteboard.general.string = command
        guard let button = copyButtons[key] else { return }
        button.setImage(UIImage(systemName: "checkmark.circle.fill"), for: .normal)
        button.tintColor = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            button.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
            button.tintColor = .systemBlue
        }
    }

    @objc private func toggleProxy() {
        if server.isRunning {
            server.stop()
            keepAlive.disable()
        } else {
            guard let value = UInt16(portField.text ?? ""), value >= 1024 else {
                server.lastError = "Puerto inválido: usa un número entre 1024 y 65535"
                refreshUI()
                return
            }
            UserDefaults.standard.set(String(value), forKey: "port")
            server.lastError = nil
            server.start(port: value)
            if backgroundSwitch.isOn {
                keepAlive.enable()
            }
        }
    }

    @objc private func portChanged() {
        let digits = (portField.text ?? "").filter { $0.isNumber }
        if digits != portField.text {
            portField.text = digits
        }
        UserDefaults.standard.set(portField.text ?? "", forKey: "port")
        updateCommandLabels()
        refreshUI()
    }

    @objc private func autoStartChanged() {
        UserDefaults.standard.set(autoStartSwitch.isOn, forKey: "autoStart")
    }

    @objc private func backgroundChanged() {
        UserDefaults.standard.set(backgroundSwitch.isOn, forKey: "backgroundKeepAlive")
        guard server.isRunning else { return }
        if backgroundSwitch.isOn {
            keepAlive.enable()
        } else {
            keepAlive.disable()
        }
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    @objc private func showQR() {
        view.endEditing(true)
        let controller = QRViewController(text: qrText)
        present(UINavigationController(rootViewController: controller), animated: true)
    }

    private static func formatBytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .binary)
    }
}

final class QRViewController: UIViewController {
    private let text: String

    init(text: String) {
        self.text = text
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "QR para la PC"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Listo",
            style: .done,
            target: self,
            action: #selector(close)
        )

        let imageView = UIImageView(image: QRCode.generate(from: text))
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .white
        imageView.layer.cornerRadius = 12
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let textLabel = UILabel()
        textLabel.text = text
        textLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textLabel.numberOfLines = 0
        textLabel.textColor = .label

        let stack = UIStackView(arrangedSubviews: [imageView, textLabel])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            imageView.widthAnchor.constraint(equalToConstant: 260),
            imageView.heightAnchor.constraint(equalToConstant: 260),
            textLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    @objc private func close() {
        dismiss(animated: true)
    }
}
