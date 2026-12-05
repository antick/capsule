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
sign-in, at most once per lapsed token, including across relaunches.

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
The system SHALL NOT send a Grok token whose saved expiry has passed or is
less than a minute away. It SHALL ask the Grok CLI in `$GROK_HOME/bin/grok`
(default `~/.grok/bin/grok`) to renew its sign-in by running `grok models`,
once per lapsed token, including across relaunches, and SHALL NOT read or send
the refresh token or write the CLI's files. To recognise a token it already
asked about, it SHALL keep only a SHA-256 digest of it, never the token.

#### Scenario: The CLI renews the sign-in
- **GIVEN** `~/.grok/auth.json` holds a lapsed token
- **WHEN** the Grok meter refreshes
- **THEN** Capsule runs `~/.grok/bin/grok models`
- **AND** reads the renewed token and fetches usage with it

#### Scenario: A token in its last seconds
- **GIVEN** `~/.grok/auth.json` holds a token that expires in under a minute
- **WHEN** the Grok meter refreshes
- **THEN** the token is not sent
- **AND** the meter is not shown as signed out

#### Scenario: The CLI cannot renew it
- **GIVEN** the CLI is missing or exits without renewing the token
- **WHEN** the Grok meter refreshes again, at any later time, even after
  Capsule restarts
- **THEN** Capsule does not run the CLI again for that token
- **AND** the meter keeps its last reading, marked stale
- **AND** a different token written later is asked about afresh

#### Scenario: Another program named grok
- **GIVEN** a program named `grok` exists outside the CLI's own folder
- **WHEN** a lapsed sign-in is renewed
- **THEN** that program is never run

### Requirement: Token counts say where they are counted
The system SHALL mark a provider's token and spend rows as counted on this Mac,
and SHALL say in a tooltip which of the provider's local apps write the logs
and what use is not included.

#### Scenario: Codex
- **GIVEN** the Codex card shows token rows
- **THEN** the heading says the counts are from this Mac
- **AND** its tooltip names the CLI, desktop app and editor extensions
- **AND** says cloud tasks and ChatGPT are not included

#### Scenario: Grok
- **GIVEN** the Grok card shows token rows
- **THEN** the heading says the counts are from this Mac
- **AND** its tooltip says only the Grok CLI writes those logs
- **AND** says Grok Bot, the Grok app and grok.com are not included
