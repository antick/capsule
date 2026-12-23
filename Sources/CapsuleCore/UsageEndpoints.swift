import Foundation

/// Where each provider's usage lives, and what it expects to be sent. The only
/// place these values live. Reading them is reading the user's own session
/// with each provider; nothing here signs in or holds a credential.
public enum UsageEndpoints {
  public static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Capsule/0.1"

  public enum Claude {
    public static let usageURL = "https://api.anthropic.com/api/oauth/usage"
    public static let betaHeader = "oauth-2025-04-20"
    public static let credentialsFile = ".credentials.json"
    public static let credentialsPath = [".claude", credentialsFile]
    public static let keychainService = "Claude Code-credentials"
    /// An account in its own `CLAUDE_CONFIG_DIR` keeps its keychain item
    /// under the service name plus `-` and this many hex characters of the
    /// folder path's SHA-256.
    public static let keychainHashLength = 8
    public static let usageCacheFile = ".claude.json"
  }

  public enum Codex {
    public static let usageURL = "https://chatgpt.com/backend-api/wham/usage"
    public static let fallbackURL = "https://chatgpt.com/backend-api/codex/usage"
    public static let tokenURL = "https://auth.openai.com/oauth/token"
    public static let clientId = "app_EMohtA1zFfdvkohgPldNB5nP"
    public static let authFile = "auth.json"
    public static let authPath = [".codex", authFile]
    public static let homeEnv = "CODEX_HOME"
    /// What one Codex credit costs to buy, for showing a balance in dollars.
    public static let dollarsPerCredit = 0.04
  }

  public enum Grok {
    public static let billingURL = "https://cli-chat-proxy.grok.com/v1/billing?format=credits"
    public static let tokenAuthValue = "xai-grok-cli"
    public static let userIdHeader = "x-userid"
    public static let homeFolder = ".grok"
    public static let authPath = [homeFolder, "auth.json"]
    public static let homeEnv = "GROK_HOME"
    /// A token this close to its saved expiry is treated as already lapsed,
    /// so it is renewed rather than sent and refused. The CLI itself renews
    /// five minutes early.
    public static let expiryMarginSeconds = 60.0
    /// The CLI inside its own folder (moved by `GROK_HOME`). Only this copy
    /// is run: a `grok` elsewhere on the Mac may be another program, such as
    /// Homebrew's unrelated regex tool.
    public static let binaryInHome = ["bin", "grok"]
    /// The CLI's command for listing its models. Running it makes the CLI
    /// renew its own lapsed sign-in, with its own client and file locks. That
    /// renewal is observed CLI behaviour, not a documented promise; if it
    /// stops, the meter falls back to its last reading.
    public static let renewArguments = ["models"]
    public static let renewTimeoutSeconds = 30.0
    /// The note naming the last lapsed token the CLI was asked to renew.
    public static let renewalMark = "grok.renewal"
  }

  public enum Cursor {
    /// The included usage for the current period — weekly on the newer
    /// plans — as the editor's dashboard shows it: total, Cursor's own
    /// models, and other models.
    public static let periodUsageURL = "https://cursor.com/api/dashboard/get-current-period-usage"
    public static let dashboardOrigin = "https://cursor.com"
    public static let dashboardReferer = "https://cursor.com/dashboard"
    public static let usageURL = "https://cursor.com/api/usage-summary"
    public static let legacyURL = "https://cursor.com/api/usage"
    public static let sessionCookie = "WorkosCursorSessionToken"
    /// Prepaid credit grants, over Cursor's own RPC with the app's token.
    public static let creditGrantsURL = "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCreditGrantsBalance"
    public static let connectProtocolHeader = "Connect-Protocol-Version"
    public static let connectProtocolVersion = "1"
    /// The Stripe account, whose negative balance is credit held.
    public static let stripeURL = "https://cursor.com/api/auth/stripe"
    /// The Grok Bot allowance.
    public static let grokBotURL = "https://cursor.com/api/dashboard/get-sand-usage-status"
    /// Each request's cost, for spend per day.
    public static let usageEventsURL = "https://cursor.com/api/dashboard/get-filtered-usage-events"
    public static let eventsPageSize = 1_000
    /// Enough for a very busy month; a longer history is cut off, not chased.
    public static let maxEventPages = 20
    /// Spend is read again at most this often.
    public static let spendRefreshSeconds = 3_600.0
    public static let stateDatabasePath = [
      "Library", "Application Support", "Cursor", "User", "globalStorage", "state.vscdb",
    ]
    public static let tokenSQL =
      "SELECT hex(value) FROM ItemTable WHERE key='cursorAuth/accessToken' LIMIT 1;"
  }
}

extension UsageEndpoints {
  public enum OpenRouter {
    public static let creditsURL = "https://openrouter.ai/api/v1/credits"
    public static let keyURL = "https://openrouter.ai/api/v1/key"
    public static let keyEnv = "OPENROUTER_API_KEY"
  }

  public enum DeepSeek {
    public static let balanceURL = "https://api.deepseek.com/user/balance"
    public static let keyEnv = "DEEPSEEK_API_KEY"
  }

  public enum Devin {
    /// Devin's desktop app keeps its Windsurf API key here.
    public static let stateDatabasePath = [
      "Library", "Application Support", "Devin", "User", "globalStorage", "state.vscdb",
    ]
    public static let authSQL = "SELECT value FROM ItemTable WHERE key='windsurfAuthStatus' LIMIT 1;"
    /// The CLI's own login, when there is one.
    public static let credentialsPath = [".local", "share", "devin", "credentials.toml"]
    public static let defaultServer = "https://server.codeium.com"
    public static let statusPath = "/exa.seat_management_pb.SeatManagementService/GetUserStatus"
    public static let clientVersion = "1.108.2"
  }

  /// Google's own CLI, run the way its docs give for scripts. Nothing of
  /// Antigravity's sign-in or servers belongs here: see the provider.
  /// Docs: antigravity.google/docs/cli/commands/usage
  public enum Antigravity {
    public struct CLIPlace: Sendable {
      public let inHome: Bool
      public let path: [String]
    }
    /// Where `agy` is installed: by Google's installer, by the Antigravity
    /// app, and by Homebrew.
    public static let cliPlaces = [
      CLIPlace(inHome: true, path: [".local", "bin", "agy"]),
      CLIPlace(inHome: true, path: [".gemini", "bin", "agy"]),
      CLIPlace(inHome: false, path: ["opt", "homebrew", "bin", "agy"]),
      CLIPlace(inHome: false, path: ["usr", "local", "bin", "agy"]),
    ]
    public static let versionArguments = ["--version"]
    /// The first version with the usage command.
    public static let minimumVersion = [1, 5, 22]
    public static let usageArguments = ["usage", "--json"]
    public static let usageCommand = "usage"
    public static let successStatus = "SUCCESS"
    /// A reading must not make the CLI replace itself.
    public static let environment = ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]
    public static let versionTimeoutSeconds = 5.0
    /// Providers are read in turn, so this waits no longer than a request may.
    public static let usageTimeoutSeconds = PollerTuning.responseTimeoutSeconds
    /// Google gives no interval for scripts; its windows are hours long, so
    /// this is plenty.
    public static let minimumGapSeconds = 600.0
    /// The note of the last run, kept across launches.
    public static let lastRunMark = "antigravity.lastRun"
    public static let signInMarkers = [
      "select login method", "not logged in", "not signed in", "unauthenticated", "authentication required",
      "please log in", "please sign in", "invalid_grant",
    ]
  }

  /// OpenCode's documented endpoint for showing Go's limits in other clients.
  /// Docs: opencode.ai/docs/console/go
  public enum OpenCodeGo {
    public static let usageURL = "https://opencode.ai/inference/go/v1/usage"
    public static let keyEnv = "OPENCODE_API_KEY"
    public static let dataHomeEnv = "XDG_DATA_HOME"
    public static let dataHome = [".local", "share"]
    public static let databasePath = ["opencode", "opencode.db"]
    public static let authPath = ["opencode", "auth.json"]
    /// The sign-ins that can hold Go: its own key, then the OpenCode login.
    public static let integrations = ["opencode-go", "opencode"]
    public static let credentialSQL = """
      SELECT value FROM credential WHERE integration_id IN ('opencode-go', 'opencode') \
      ORDER BY COALESCE(active, 0) DESC, integration_id = 'opencode-go' DESC, time_updated DESC;
      """
  }

  public enum ClaudeConsole {
    /// The Console's own web API, reached with its session cookie.
    public static let base = "https://platform.claude.com"
    public static let organizationsPath = "/api/organizations"
    public static let cookieName = "sessionKey"
    public static let subscriptionProgram = "subscription_api_credit"
    /// The grant changes monthly; once read, an hour is plenty.
    public static let refreshSeconds = 3_600.0
  }
}

/// Keys the user pastes into Settings, kept in a file only they can read.
public enum StoredKey: String, Sendable, CaseIterable {
  case openrouter, deepseek, opencodeGo = "opencode-go", devin, claudeConsole = "claude-console"

  public static let fileName = "keys.json"
}

/// The tool every keychain read goes through. See `keychainPassword`.
public enum KeychainTool {
  public static let path = "/usr/bin/security"
  public static let timeoutSeconds = 5.0
}
