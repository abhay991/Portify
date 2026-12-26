# Portify

**Never remember a localhost port number again.**

Portify is a native macOS menu-bar app that maps memorable `.localhost` domains to local development server ports via a built-in reverse proxy. Type `myapp.localhost` instead of `localhost:3000`.

![Portify in light and dark mode](screenshot.png)

## Features

- **Local domain mapping** — route `myapp.localhost` to `localhost:3000`, `api.localhost` to `localhost:8080`, etc.
- **Built-in reverse proxy** — HTTP reverse proxy using Network.framework, bound to loopback only
- **Zero configuration DNS** — `.localhost` domains resolve natively in browsers per [RFC 6761](https://datatracker.ietf.org/doc/html/rfc6761), no `/etc/hosts` editing required
- **Dev server detection** — finds web servers running from your project folders and offers to give them a domain
- **Port health monitoring** — real-time TCP health checks show which services are running
- **Menu bar access** — quick-glance project status and one-click browser launch from the menu bar
- **Search & organize** — filter, enable/disable, and manage all your local projects
- **Notifications** — know when a project starts, or when a new dev server could use a domain; mute any of them
- **Native macOS** — SwiftUI interface with light/dark mode, keyboard shortcuts, and system notifications
- **Privacy-first** — no cloud, no accounts, no telemetry. Everything stays on your machine.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode 15+ (only to build from source)

## Installation

### Download

1. Download `Portify.zip` from the [Releases page](https://github.com/abhay991/Portify/releases) and unzip it. You don't need Xcode.
2. Move `Portify.app` to Applications and open it.
3. macOS will warn that Apple could not verify the app, because it isn't notarized. Click **Done** (not Move to Trash), then go to **System Settings → Privacy & Security** and click **Open Anyway**.
4. In Portify's Settings, click **Set Up…** next to "Web addresses without a port". This needs your administrator password, because it adds a rule that forwards port 80 to Portify and a startup service that keeps it on. The exact scripts are in [`PortForwardingScripts.swift`](Portify/Services/PortForwardingScripts.swift).

### Build from Source

```bash
git clone https://github.com/abhay991/Portify.git
cd Portify
open Package.swift
```

In Xcode: select the `Portify` scheme, then **Product → Run** (⌘R).

### Build the App

```bash
./scripts/build-app.sh
```

This creates `dist/Portify.app`, which you can move to Applications. Notifications and Start at login only work in the packaged app, not when run from source.

To copy Portify to another Mac, run `./scripts/package-app.sh` and send `dist/Portify.zip`. The app isn't notarized by Apple, so on another Mac you'll see a warning that Apple could not verify it is free of malware. To open it, either:

- click **Done** (not Move to Trash), then go to **System Settings → Privacy & Security** and click **Open Anyway**, or
- build it on that Mac from source, which avoids the warning.

## How It Works

### Domain Resolution

`.localhost` subdomains (like `myapp.localhost`) resolve to `127.0.0.1` natively in modern browsers per RFC 6761 — no DNS configuration needed.

`.dev.localhost`, `.app.localhost` and `.api.localhost` work the same way.

`.test`, `.internal`, `.lan`, `.home.arpa` and any custom ending you add (such as `.loc`) need a one-time setup, offered when you pick one. It adds a file to `/etc/resolver/` that points that ending at Portify's DNS responder on `127.0.0.1:53535`, so those domains resolve only while Portify is running.

### Reverse Proxy

Portify runs a lightweight TCP reverse proxy on `127.0.0.1:8080` (loopback only). A one-time setup in Settings adds a macOS packet filter (`pf`) rule that forwards port 80 to it, so addresses need no port, and a small startup service that turns the rule back on after a restart. **Remove…** in Settings undoes both. When a request arrives:

1. The `Host` header is parsed from the HTTP request
2. The domain is looked up in the routing table
3. The request is forwarded to the configured destination port with `X-Forwarded-*` headers added
4. The response is streamed back to the client

The proxy handles all standard HTTP methods (GET, POST, PUT, PATCH, DELETE, OPTIONS, HEAD) with full body streaming.

## Architecture

```
Portify/
├── App/            — App entry point, lifecycle, state management
├── Core/           — Proxy engine, router, domain manager, port monitor
├── Models/         — Project and settings data models
├── Services/       — SQLite store, browser service, system integration
└── Views/          — SwiftUI views (dashboard, project list, menu bar)
```

Key design decisions:
- **Network.framework** `NWListener` for the proxy (raw TCP control, not URLSession)
- **SQLite3 C API** directly (zero external dependencies)
- **Loopback-only binding** — the proxy is never exposed to the network
- **Swift concurrency** (actors, async/await) throughout

## Security

- Proxy binds exclusively to `127.0.0.1` — never exposed to the local network
- All destination addresses are validated
- Proxy-loop detection prevents self-referencing routes
- Malformed HTTP requests are handled safely (400 response)
- Private keys (for future HTTPS support) stored in macOS Keychain only
- Setup steps that need your administrator password run fixed scripts; custom domain endings are strictly validated before they are used in one

## Known Limitations

- Local domains are served over HTTP only; HTTPS is not supported yet
- A macOS update can reset `/etc/pf.conf`; if domains stop loading without a port, click **Set Up…** in Settings again
- Dev servers running in Docker are not detected automatically

## License

[MIT](LICENSE)
