## Purpose

Delta against `../../../native-appkit-migration/specs/usage-providers/spec.md`.
One narrow exception to reading without a helper process: the user's own Grok
CLI may be run to renew its own lapsed sign-in.

## MODIFIED Requirements

### Requirement: Providers are read without a helper process or interpreter
The system SHALL read usage and local activity using only the application
process and the operating system's own networking and file APIs, without
spawning a helper, a script runtime, or a bundled interpreter, except that the
Grok reader MAY run the user's Grok CLI from its own folder to renew a lapsed
sign-in, at most once per lapsed token.

#### Scenario: Refresh while watching processes
- **GIVEN** Capsule is running with every provider enabled
- **AND** every saved sign-in is still valid
- **WHEN** a refresh interval elapses and all providers are fetched
- **THEN** no child process is spawned by Capsule

#### Scenario: Manual refresh
- **GIVEN** the user asks a single provider to refresh now
- **AND** its saved sign-in is still valid
- **WHEN** that fetch runs
- **THEN** no child process is spawned by Capsule

## ADDED Requirements

### Requirement: A lapsed Grok sign-in is renewed by the Grok CLI
The system SHALL NOT send a Grok token whose saved expiry has passed. It SHALL
ask the Grok CLI in `$GROK_HOME/bin/grok` (default `~/.grok/bin/grok`) to
renew its sign-in by running `grok models`, once per lapsed token, and SHALL
NOT read or send the refresh token or write the CLI's files.

#### Scenario: The CLI renews the sign-in
- **GIVEN** `~/.grok/auth.json` holds a lapsed token
- **WHEN** the Grok meter refreshes
- **THEN** Capsule runs `~/.grok/bin/grok models`
- **AND** reads the renewed token and fetches usage with it

#### Scenario: The CLI cannot renew it
- **GIVEN** the CLI is missing or exits without renewing the token
- **WHEN** the Grok meter refreshes again, at any later time
- **THEN** Capsule does not run the CLI again for that token
- **AND** the meter keeps its last reading, marked stale
- **AND** a different token written later is asked about afresh

#### Scenario: Another program named grok
- **GIVEN** a program named `grok` exists outside the CLI's own folder
- **WHEN** a lapsed sign-in is renewed
- **THEN** that program is never run

### Requirement: Token counts name the logs they come from
The system SHALL label a provider's token and spend rows with the tool whose
local logs they are counted from, and SHALL say that use elsewhere is not
included.

#### Scenario: Grok
- **GIVEN** the Grok card shows token rows
- **THEN** the heading names the Grok CLI
- **AND** its tooltip says use in other Grok apps or on the web is not included
