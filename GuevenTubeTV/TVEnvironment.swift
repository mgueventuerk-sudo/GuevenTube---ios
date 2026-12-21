import Foundation
import GuevenCore

/// tvOS hat keinen WebView: Der PO-Token (BotGuard) lässt sich hier nicht prägen. Wege, die ihn verlangen (Web), werden
/// übersprungen; der TV-Client (mit Anmeldung per Gerätecode) braucht ihn nicht.
actor TVPoTokens: PoTokenProviding {
    var status: String { "nicht verfügbar (tvOS)" }
    func tokens(videoId: String, visitorData: String?, generate: Bool) async -> PoTokens? { nil }
    func streamingTokens(visitorData: String?) async -> PoTokens? { nil }
}

/// Kompositionswurzel für Apple TV: dieselben Dienste wie auf dem iPhone, ohne Downloads, Widget, Kopplung und Kamera.
final class AppEnvironment: @unchecked Sendable {
    let transport: HTTPTransport
    let secrets: SecretStoring
    let accounts: KeychainAccountStore
    let auth: AuthTokenManager
    let oauth: OAuthClient
    let config: InnerTubeConfigProvider
    let innerTube: InnerTubeService
    let playerScripts: PlayerScriptRepository
    let solver: EJSChallengeSolver
    let registry: PlayerClientRegistry
    let health: RouteHealth
    let resolver: StreamResolver
    let poTokens: TVPoTokens
    let values: StringValueStore
    let settings: SettingsStore
    let library: LocalLibrary
    let sponsorBlock: SponsorBlockClient
    let profileLock: ProfileLock
    let deArrow: DeArrowClient
    let kidsGuard: KidsTimeGuard

    static let shared = AppEnvironment()

    private init() {
        // Der Schlüsselbund überlebt das Löschen der App: Beim ersten Start nach einer Neuinstallation wird er geleert.
        FreshInstall.wipeKeychainIfNeeded()
        let fm = FileManager.default
        // tvOS darf nur in Caches dauerhaft schreiben (Application Support ist nicht beschreibbar): alles liegt dort.
        let caches = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        func dir(_ name: String) -> URL {
            let u = caches.appendingPathComponent(name, isDirectory: true)
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }
        // Startargument `-offlineMock YES` (nur UI-Tests): feste Suchtreffer statt YouTube.
        let transport: any HTTPTransport = UserDefaults.standard.bool(forKey: "offlineMock") ? OfflineMockTransport() : URLSessionTransport()
        let keychain = KeychainSecretBackend()
        let secrets = BackendSecretStore(backend: keychain)
        let values = DefaultsStringStore()
        let accounts = KeychainAccountStore(backend: keychain)
        let config = InnerTubeConfigProvider(transport: transport)
        let oauth = OAuthClient(transport: transport, tvScriptUrl: { await config.config().tvScriptUrl })
        let auth = AuthTokenManager(store: accounts, oauth: oauth)
        let innerTube = InnerTubeService(transport: transport, config: config, auth: auth, secrets: secrets)
        let scripts = PlayerScriptRepository(transport: transport, directory: dir("player-scripts"))
        let solver = SolverFactory.make(playerScripts: scripts, directory: dir("solver"))
        let registry = PlayerClientRegistry(
            transport: transport, cacheFile: dir("clients").appendingPathComponent("profiles.json"),
            profilesUrl: { values.string("clients.profilesUrl") }, signedConfig: { nil })
        let health = RouteHealth(store: DefaultsPreferredRouteStore(), clock: { Int64(ProcessInfo.processInfo.systemUptime * 1000) })
        let poTokens = TVPoTokens()
        let resolver = StreamResolver(endpoint: innerTube, registry: registry, solver: solver, scripts: scripts,
                                      poTokens: poTokens, health: health, autoPoToken: false, alwaysPoToken: false)
        let profileLock = ProfileLock(store: BackendProfileLockStore(backend: keychain, plain: values))
        self.transport = transport; self.secrets = secrets; self.accounts = accounts; self.auth = auth; self.oauth = oauth
        self.config = config; self.innerTube = innerTube; self.playerScripts = scripts; self.solver = solver
        self.registry = registry; self.health = health; self.resolver = resolver; self.poTokens = poTokens; self.values = values
        self.settings = SettingsStore(file: dir("settings").appendingPathComponent("settings.json"), defaultsKey: "tv.settings")
        self.library = LocalLibrary(file: dir("library").appendingPathComponent("library.json"))
        self.sponsorBlock = SponsorBlockClient(transport: transport)
        self.profileLock = profileLock
        self.deArrow = DeArrowClient(transport: transport)
        self.kidsGuard = KidsTimeGuard(usage: DefaultsKidsUsageStore(), profileLock: profileLock)
    }
}
