# Soundiver

An audio database manager and sampler. One folder per system:

- `macOS`: the Mac app and its plug-ins. Read `macOS/AGENTS.md` before you change anything there.
- `Windows`: the same app on Windows, from the Mac's sources. Read `Windows/AGENTS.md` too.

Rules for the whole repository:

- Nothing private: no paths of your computer, no team id, no keys, no names of sessions or clients.
- Only code that may be published under the GPL 3.0. What comes from others goes in `Vendor`, with its license, and in `THIRD-PARTY-NOTICES.md`. The full text of its license, and its notices, also go in `THIRD-PARTY-LICENSES.txt`, which comes with the app and the plug-ins: also for what the build downloads.
- Avid's definitions of the Pro Tools scripting protocol are confidential: never add `PTSL.proto`, nor code generated from it.
- What users will notice goes in `CHANGELOG.md`, under "Unreleased".
