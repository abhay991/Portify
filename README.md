# Portify

**Never remember a localhost port number again.**

Portify is a free Mac app that gives your local projects real names. Type `store.localhost` in your browser instead of `localhost:3000`.

[![Latest version](https://img.shields.io/github/v/release/abhay991/Portify?include_prereleases&label=version&color=2f6bff)](https://github.com/abhay991/Portify/releases)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-555?logo=apple)
![Apple silicon and Intel](https://img.shields.io/badge/works%20on-Apple%20silicon%20%26%20Intel-555)
[![MIT license](https://img.shields.io/badge/license-MIT-2ea44f)](LICENSE)

**⬇️ [Download for Mac](https://github.com/abhay991/Portify/releases)** · [How to install](#-install)

![Portify in light and dark mode](screenshot.png)

## 🤔 Why use it?

When you work on a few projects at once, it's hard to remember which one is on which port. Portify gives each one a name you choose:

| 😵 Without Portify | 😌 With Portify |
| --- | --- |
| `localhost:3000` | `store.localhost` |
| `localhost:4000` | `payments.localhost` |
| `localhost:5173` | `admin.test` |

It works with any dev server that opens in a browser over HTTP, such as Next.js, Vite, Rails or Django. With `.localhost` addresses, you usually don't need to change anything in your project.

## ✨ Features

### 🔍 Finds your dev servers for you

Start a project the way you always do. Portify notices it and lists it under **Running on This Mac**. Click **Add Domain** and the name, address and port are already filled in. Don't want one listed? Click **Hide**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/add-project-dark.png">
  <img src="docs/screenshots/add-project-light.png" alt="The add project form, filled in for a dev server called docs-site" width="520">
</picture>

### 🖱️ Open projects from the menu bar

Click the Portify icon at the top of your screen to see what's running. Click a project to open it in your browser, or copy its address.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menu-bar-dark.png">
  <img src="docs/screenshots/menu-bar-light.png" alt="The Portify menu showing three running projects" width="520">
</picture>

### 🟢 See what's running at a glance

A green dot means a project is running, and an orange dot means it's stopped. Choose cards, a list or icons, search by name or address, or show only the running ones.

<table>
<tr>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/list-dark.png">
  <img src="docs/screenshots/list-light.png" alt="Projects shown as a list">
</picture>
</td>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/icons-dark.png">
  <img src="docs/screenshots/icons-light.png" alt="Projects shown as icons">
</picture>
</td>
</tr>
<tr>
<td align="center">List</td>
<td align="center">Icons</td>
</tr>
</table>

Right-click a project to open it, copy its address, edit it, turn it off or delete it.

### 🌐 Choose how your addresses end

`.localhost` works right away. You can also use `.test`, `.internal`, `.lan` or `.home.arpa`, or make up your own, such as `.loc`. Those need a quick one-time setup. Portify won't let you pick an ending that real websites use, like `.com`, so you can't block a real site by accident.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/domain-endings-dark.png">
  <img src="docs/screenshots/domain-endings-light.png" alt="The Domain Endings page, listing built-in and custom endings">
</picture>

### 🔔 Get notified when a server starts

Portify can tell you when a project is running, and you can click the notification to open it. It can also offer to name a new server it finds. You can turn off either kind, or mute a single project.

### ⚙️ Set it once and forget it

Portify can open when you log in and start working right away. It follows your Mac's light or dark mode, or you can pick one.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-dark.png">
  <img src="docs/screenshots/settings-light.png" alt="Portify settings">
</picture>

### 🔒 Private by design

No account, no cloud and no tracking. Your projects are stored only on your Mac, and Portify doesn't accept connections from other devices.

## 🚀 Coming soon

- 🔐 **HTTPS support:** open your projects at `https://store.localhost`, with a certificate your Mac trusts. Planned for an upcoming release.

## 📦 Install

1. Download `Portify.zip` from the [Releases page](https://github.com/abhay991/Portify/releases) and unzip it.
2. Move `Portify.app` to Applications and open it.
3. macOS will warn that Apple could not verify the app. Click **Done** (not Move to Trash), then go to **System Settings → Privacy & Security** and click **Open Anyway**.
4. In Portify's Settings, click **Set Up…** next to "Web addresses without a port" and enter your Mac's password.

Then start a project, click **Add Domain**, and open its new address.

## 💬 Common questions

**Why does macOS warn me about the app?**
Portify is in beta and isn't notarized by Apple yet, so macOS can't vouch for it. If you'd rather not skip the warning, you can [build it yourself](#%EF%B8%8F-build-from-source).

**Why does it need my password?**
Browsers use port 80 when an address has no port number, and macOS protects that port. Portify adds a rule that sends that traffic to itself, and a small startup service that keeps the rule on after a restart. You can [read the exact scripts](Portify/Services/PortForwardingScripts.swift), and **Remove…** in Settings undoes them.

**My address doesn't load. What should I check?**
1. Your dev server is running. Its dot in Portify should be green.
2. The **Proxy** switch in Portify is on.
3. "Web addresses without a port" in Settings says **Working**. If not, click **Set Up…**.
4. The address starts with `http://`, not `https://`.

**My dev server says the host is blocked or not allowed.**
Some tools, such as Vite and Django, only accept addresses they know. Use a `.localhost` address, or add your address to the tool's allowed hosts setting.

**Does it work with HTTPS or Docker?**
HTTPS isn't supported yet, but it's [planned](#-coming-soon). Servers in Docker aren't found automatically, but you can add one yourself with **Add Project** if its port is available on your Mac.

**Can people on my network open my projects through Portify?**
No. Portify only accepts connections from your own Mac.

---

# 🧑‍💻 For developers

## 🛠️ Build from source

You need Xcode 15 or later.

```bash
git clone https://github.com/abhay991/Portify.git
cd Portify
swift run
```

Or open `Package.swift` in Xcode, select the `Portify` scheme and press ⌘R. Run the tests with `swift test`.

### Build the App

```bash
./scripts/build-app.sh
```

This creates `dist/Portify.app`, which you can move to Applications. Notifications and Start at login only work in the packaged app, not when run from source.

To copy Portify to another Mac, run `./scripts/package-app.sh` and send `dist/Portify.zip`. The app isn't notarized by Apple, so on another Mac you'll see a warning that Apple could not verify it is free of malware. To open it, either:

- click **Done** (not Move to Trash), then go to **System Settings → Privacy & Security** and click **Open Anyway**, or
- build it on that Mac from source, which avoids the warning.

## 🧩 How it works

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

The proxy handles all standard HTTP methods (GET, POST, PUT, PATCH, DELETE, OPTIONS, HEAD), streams bodies in both directions, and supports WebSockets, so live reload works.

## 🏗️ Architecture

```
Portify/
├── App/            — App entry point and state
├── Core/           — Proxy, router, DNS responder, server detection, port monitor
├── Models/         — Project and settings data models
├── Services/       — SQLite store, notifications, browser and system integration
└── Views/          — SwiftUI views
```

Key design decisions:
- **Network.framework** `NWListener` for the proxy (raw TCP control, not URLSession)
- **SQLite3 C API** directly (zero external dependencies)
- **Loopback-only binding** — the proxy is never exposed to the network
- **Swift concurrency** (actors, async/await) throughout

## 🛡️ Security

- Proxy binds exclusively to `127.0.0.1` — never exposed to the local network
- Proxy-loop detection prevents self-referencing routes
- Malformed HTTP requests are handled safely (400 response)
- Setup steps that need your administrator password run fixed scripts; custom domain endings are strictly validated before they are used in one

## ⚠️ Known limitations

- Local domains are served over HTTP only; HTTPS is planned for an upcoming release
- A macOS update can reset `/etc/pf.conf`; if domains stop loading without a port, click **Set Up…** in Settings again
- Dev servers running in Docker are not detected automatically

## 📄 License

[MIT](LICENSE)
