# Changelog

All notable changes to Browser Router are documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - Unreleased

### Added

- **Rules for a site:** open links to a domain and its subdomains in a chosen browser, whichever app opened them. For example, *meet.google.com → Google Chrome*. They also work for links from senders that can't be identified, such as command-line tools and scripts.
  - A rule for `google.com` also matches `meet.google.com`, but not `notgoogle.com`. When several rules match, the longest domain wins.
  - International domains match in either form (`bücher.de` or `xn--bcher-kva.de`).
- **Rules for an app and a site together**, in one rules table. For example, *Slack · github.com → Microsoft Edge*.
- **Settings → Rules** is one table, sorted in the order the rules are checked: more specific rules come first. Its last row is the fallback browser, which can be changed there. The **Add/Edit Rule** sheet sets **From** (any app or one app) and **Links to** (any website or one site).
- The menu's **Rules** submenu lists all rules in the same order. Click one to select it in Settings.
- **Rules from recent links:** in the menu's **Recent** submenu, each entry offers **New Rule for ‹app›…**, **New Rule for ‹host›…** and **New Rule for ‹app› and ‹host›…**, or **Edit Rule…** when that rule already exists. The sheet opens filled in; nothing is saved until you click **Add** or **Save**.
- **Settings → Diagnostics → Test Rules…:** pick an app (or **Unknown sender**) and paste a URL to see which browser would open it and why, and which rule a more specific one overrode. The URL isn't opened, stored or logged.
- The diagnostic report lists rules without their domains.

### Changed

- Rules are now checked from the most specific: a rule with a site before one without, a longer site before a shorter one, and for the same site, a rule for an app before one for any app. **An app's rule for any website no longer applies to a link that matches a rule with a site.** If that rule's browser isn't installed, you're asked what to do; a less specific rule isn't used instead.
- The configuration file format is now version 2: app rules move from `rules` to `routingRules`, the one list for all rules. Browser Router 1.1 upgrades a 1.0 file automatically the first time it starts. It saves the original as `config.v1.backup.json` first.
- A configuration file with a `schemaVersion` below 1 is now treated as version 1 and upgraded the same way.
- Browser Router 1.0 opens an upgraded file read-only: no rules apply, every link opens in the fallback browser, and the file is never overwritten. The README explains how to go back to 1.0.
- The **Settings → General** toggle is now called **Route links using rules**. When it's off, no rules apply, including rules with a site.
- Recent links and Diagnostics show the reason **domain rule** when a rule for a site chose the browser, and **app and domain rule** when a rule for an app and a site did.

### Removed

- The menu's **Browsers** submenu. A browser's bundle ID is listed in the diagnostic report (**Settings → Diagnostics → Copy Diagnostic Report**).

### Known limitations

- A site matches the link's host only: no paths, ports or wildcards. Local HTML files use only an app's rule for any website.
- Links that an app sends together in one request use a rule with a site only if they all match the same one.
- IP addresses aren't matched by sites.
- Every 1.0.0 limitation below still applies, except "Rules are per app only".

## [1.0.0] - 2026-11-27

First public release.

### Added

- Routes each link to a browser chosen **by the app that opened it**. Set Browser Router as the default web browser and add rules such as *Slack → Firefox*. Links from apps without a rule open in a fallback browser (Safari by default).
- Reliable source detection from the sending process of each link request. Rules apply only when the sender is the app itself or a helper inside it. Unknown senders always go to the fallback browser.
- An optional, less reliable match for programs started by a rule's app, such as `open` in VS Code's terminal. Off by default.
- Links are passed on unchanged, including query parameters and fragments. Several links at once and HTML files are handled too.
- A menu-bar menu: routing on/off, default-browser status, fallback browser, rules, recently routed links (hosts only), installed browsers (click to copy a bundle ID), Open and Reload Configuration, Refresh Browsers.
- Settings:
  - **General:** routing toggle, fallback browser, default-browser status, Launch at Login, notifications on routing errors, and the optional parent-process match.
  - **Rules:** add, edit, enable, disable and remove rules, with a searchable list of installed apps, **Choose App…** and **Enter Bundle ID…**.
  - **Diagnostics:** status, a **Test Source Detection** tool, recent routing events, and **Copy Diagnostic Report** (no URLs or hosts).
- Automatic discovery of installed browsers.
- When a rule's browser is missing or fails to open: a notification with **Open in ‹fallback›** and **Copy Link**, or an alert when notifications are off or not allowed.
- A JSON configuration file in `~/Library/Application Support/BrowserRouter/config.json` that you can edit by hand and that is reloaded automatically.
  - Malformed files, and files from a newer version, are never overwritten.
  - Unknown keys are kept.
  - Future format changes are upgraded automatically, with a backup of the original file.
- No network access, no telemetry, no stored browsing history.
- A universal app (Apple silicon and Intel) for macOS 14 or later, distributed as a disk image with a SHA-256 checksum.

### Known limitations

- **Not notarized; ad-hoc signed.** macOS blocks the first launch and the first launch after every update. Approve it in **System Settings → Privacy & Security → Open Anyway**, which needs Touch ID or an administrator password.
- **Tested only on macOS 27.2 on Apple silicon.** macOS 14–26 and Intel Macs are supported but untested.
- Short-lived senders (command-line tools, scripts, `open`) can't be identified, so their links open in the fallback browser.
- Apps that open links in a built-in or fixed browser can't be routed (for example VS Code with `workbench.externalBrowser` set).
- Rules are per app only. There are no rules by domain or URL.
- When notifications are off or not allowed, a routing-error alert blocks other links until it's closed.
- Pending notification choices are cancelled when the app quits.
- Diagnostics are kept in memory only.
- No automatic updates and no update check.
- Memory use can stay around 50–60 MB after the Settings window has been opened (about 20 MB otherwise).
- Plain, unsigned disk image.
- English only.

### Notes

- Install by dragging the app from the disk image to Applications, then follow the [Install](README.md#install) steps to get past Gatekeeper.
- The binary is universal (arm64 and x86_64). The Intel build is compiled from the same source but hasn't been tested on an Intel Mac.

[1.1.0]: https://github.com/peakercope/browser-router/releases/tag/v1.1.0
[1.0.0]: https://github.com/peakercope/browser-router/releases/tag/v1.0.0
