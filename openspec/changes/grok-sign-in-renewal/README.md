# Grok sign-in renewal and token sources

The Grok meter dropped to "not signed in" between Grok CLI runs. The CLI's
access token in `~/.grok/auth.json` lasts about six hours and renews only
while the CLI runs, so Capsule sent a lapsed token and xAI refused it.

## What changes

1. **A lapsed token is never sent.** The reader checks the `expires_at` the
   CLI writes and counts a token lapsed a minute early, so it is never sent
   in its last seconds and refused. A lapsed sign-in is not a sign-out: the
   meter keeps its last reading, marked stale.
2. **The CLI renews its own sign-in.** For each lapsed token, once, Capsule
   runs the CLI from its own folder (`$GROK_HOME/bin/grok`, by default
   `~/.grok/bin/grok`) with `grok models`, then reads the file again. Capsule
   never uses the refresh token, never acts as the CLI's sign-in client, and
   never writes Grok's files. It never runs a `grok` found anywhere else, and
   never asks again about a token it has asked about, even after a relaunch, so
   a CLI whose sign-in has truly ended cannot be made to start its browser
   sign-in repeatedly. Only a SHA-256 digest of that token is kept.
   The command-line tool does not renew.
3. **Token counts say where they are counted.** The card's token rows count
   logs on this Mac. The heading now says "This Mac", and its tooltip names
   the local apps that write those logs (for Codex: the CLI, desktop app and
   editor extensions) and what is not included (for Grok: Grok Bot, the Grok
   app and grok.com, which keep no logs here).

## Why this way

CodexBar and QuotaBar, two open source usage apps, read the CLI's cached
credential and leave renewal to the CLI. Grok Bot keeps no local token logs,
and the Grok desktop app's session store is an undocumented binary format,
so neither can be counted honestly.
