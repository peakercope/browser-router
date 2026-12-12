<p align="center"><img src="docs/images/icon.png" width="128" height="128" alt="Browser Router icon"></p>

# Browser Router

[![CI](https://github.com/peakercope/browser-router/actions/workflows/ci.yml/badge.svg)](https://github.com/peakercope/browser-router/actions/workflows/ci.yml)

A small macOS menu-bar app that opens each link in the browser you choose **for the site it points to**, **for the app the link came from**, or **for both**. For example, Google Meet links can open in Google Chrome, GitHub links from Slack in Microsoft Edge, other links from Slack and VS Code in Firefox, and everything else in Safari.

<p align="center"><img src="docs/images/menu.png" width="420" alt="The Browser Router menu"></p>

## What it does

You set Browser Router as your default web browser. When an app opens a link, Browser Router checks your rules and passes the link, unchanged, to the browser they choose. A rule picks a browser for:

- **a site**, such as `meet.google.com`, whichever app opened the link;
- **an app**, such as Slack, whatever the link;
- **an app and a site together**, such as GitHub links from Slack.

Every other link goes to your **fallback browser**.

| Link | From | Opens in |
|---|---|---|
| `meet.google.com` | any app | Google Chrome |
| `github.com` | Slack | Microsoft Edge |
| any other link | Slack | Firefox |
| any link | Visual Studio Code | Firefox |
| any other link | any other app | Safari (the fallback) |

It's free, open source, and has no account, subscription, network access or telemetry.

## How it decides

Your rules are one list, and Browser Router works out its order for you: more specific rules are checked first. The first enabled rule that matches the link chooses the browser:

1. **Rules with a site.** A rule for `google.com` matches `google.com` and its subdomains such as `meet.google.com`, but not `notgoogle.com`. A longer site comes first, so a rule for `meet.google.com` beats one for `google.com`. For the same site, a rule for an app comes before a rule for any app.
2. **Rules for an app, on any website.**
3. **The fallback browser** for everything else.

A rule that names an app applies only when the app that sent the link was identified reliably (see below). Rules for any app don't depend on who sent the link, so they also work for links from senders that can't be identified, such as command-line tools and scripts.

For example, with these rules and Safari as the fallback browser:

- Slack · `github.com` → Google Chrome
- `gist.github.com` → Brave
- `github.com` → Microsoft Edge
- Slack → Firefox

| Link | From | Opens in | Because of |
|---|---|---|---|
| `github.com/…` | Slack | Google Chrome | the rule for Slack and `github.com` |
| `api.github.com/…` | Slack | Google Chrome | the same rule: a site includes its subdomains |
| `github.com/…` | Mail | Microsoft Edge | the rule for `github.com` |
| `gist.github.com/…` | Slack | Brave | the rule for `gist.github.com`: a longer site comes before an app |
| `example.com` | Slack | Firefox | the rule for Slack |
| `github.com/…` | a script that can't be identified | Microsoft Edge | the rule for `github.com`: the Slack rule needs an identified sender |
| `example.com` | a script that can't be identified | Safari | no rule: the fallback browser |

If a matching rule's browser isn't installed, Browser Router asks what to do (see [General settings](#general-settings)). It doesn't fall back to a less specific rule instead. When routing is turned off, every link opens in the fallback browser and no rules apply.

### How the sending app is identified

When an app asks macOS to open a link, macOS sends Browser Router an Apple Event that names the **process that sent it**. Browser Router looks up that process while it handles the event:

- **The process is an app** (for example Slack): the rules for that app apply.
- **The process is a helper inside an app** (for example "Slack Helper" inside `Slack.app`): the rules for the app that contains it apply.

Rules that name an app are applied only to these two **high-confidence** matches. Any other sender (unknown, already quit, or a command-line tool) gets no rule that names an app: its links use a matching rule for any app, or the fallback browser. Browser Router never guesses from the frontmost window.

A third, less reliable match is **off by default**: in **Settings → General → Advanced**, *Also match apps started from a rule's app* applies a rule to programs started by that app, for example `open` run in VS Code's terminal.

## Limitations

Please read these before you install. Browser Router tells you when it can't identify a source instead of applying a rule that might be wrong.

- **Short-lived senders can't be identified.** Command-line tools, scripts and the `open` command often exit before Browser Router can look them up. Their links go to the fallback browser unless a rule for any app matches them.
- **Apps that don't use the default browser can't be routed.** Some apps open links in their own built-in browser or always in a fixed browser. For example, VS Code with `workbench.externalBrowser` set opens links itself, and they never reach Browser Router.
- **A site matches the link's host only.** A rule can't match a path, a port or part of a URL, and there are no wildcards. Local HTML files have no host, so only rules for an app on any website apply to them.
- **Links sent together use a rule with a site only if they all match the same one.** An app that opens several links in one request gets one decision for all of them. If they match different rules with a site, or only some of them match, the app's rule for any website or the fallback browser is used instead.
- **IP addresses aren't matched** by sites. Links like `http://192.168.1.1` use the app's rule for any website or the fallback browser.
- **Error alerts block other links.** If the target browser can't be opened and notifications are off or not allowed, an alert asks what to do. Other links wait until it's closed.
- **Pending notification choices are cancelled when Browser Router quits.**
- **Diagnostics are kept in memory only** and are cleared when the app quits.
- **Not notarized.** The app is ad-hoc signed, so macOS blocks it the first time and again **after every update**. You approve it once each time in System Settings, which needs Touch ID or an administrator password (see [Install](#install)).
- **No automatic updates** and no update check. Browser Router never connects to the network.
- **Memory:** about 20 MB at idle. After the Settings window has been opened it can stay around 50–60 MB until Browser Router quits. That's the cost of the Settings interface, not a leak.
- The disk image is a plain drag-to-install image and isn't signed (the app inside is ad-hoc signed).

## Requirements

- macOS 14 (Sonoma) or later.
- Apple silicon or Intel. The app is a universal binary.

## Install

1. Download **`BrowserRouter-<version>.dmg`** and **`BrowserRouter-<version>.dmg.sha256`** from the [latest release](https://github.com/peakercope/browser-router/releases/latest).
2. Check the download in Terminal:
   ```sh
   cd ~/Downloads
   shasum -a 256 -c BrowserRouter-<version>.dmg.sha256
   ```
   It must print `BrowserRouter-<version>.dmg: OK`. If it doesn't, delete the files and download them again.
3. Open the disk image. Drag **Browser Router** onto the **Applications** folder in the window, then **eject the disk image**.
   Don't open the app from the disk image. An approval given there doesn't carry over to the copy in Applications. If the image is later ejected, macOS keeps pointing your default browser and login item at a copy that's gone.
4. Open **Browser Router** from your Applications folder. macOS shows **"Browser Router" Not Opened**: *Apple could not verify "Browser Router" is free of malware…* Click **Done**.
5. Open **System Settings → Privacy & Security**. In the **Security** section, next to *"Browser Router" was blocked to protect your Mac*, click **Open Anyway**.
6. In the **Open "Browser Router"?** dialog, click **Open Anyway**. Then use Touch ID or enter an administrator's name and password.
7. Browser Router starts and its icon appears in the menu bar. It has no Dock icon. From now on it opens without these steps until you update it.
8. Make it your default browser: **System Settings → Desktop & Dock → Default web browser → Browser Router**. If it isn't the default, the Browser Router menu also offers **Make Browser Router the Default Browser…**.

   <img src="docs/images/default-browser.png" width="520" alt="System Settings → Desktop & Dock → Default web browser: Browser Router">

9. Add your rules in **Settings → Rules** (see [Using it](#using-it)).

Steps 4–7 were tested on macOS 27. Earlier macOS versions may word the dialogs differently. Apple describes the same **Open Anyway** steps in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac).

**Why the warning?** Apple's Gatekeeper only trusts apps signed with a paid Developer ID certificate and notarized by Apple. Browser Router isn't. The checksum and the published source commit are how you can check what you're running.

## Using it

### The menu

The menu-bar menu shows:
- whether routing is enabled, with a toggle;
- whether Browser Router is the default browser;
- your fallback browser;
- **Rules**: your rules, in the order they're checked. Click one to edit it;
- **Recent**: the newest routed links, as time, app → browser and the host only. Hover over an entry for **New Rule for ‹app›…**, **New Rule for ‹host›…** and **New Rule for ‹app› and ‹host›…**, or **Edit Rule…** when that rule already exists. The rule sheet opens already filled in; pick a browser and click **Add**.

It also has **Settings…**, **Open Configuration File**, **Reload Configuration**, **Refresh Browsers** and **Quit**.

### Rules

<p align="center"><img src="docs/images/settings-rules.png" width="560" alt="Settings → Rules"></p>

**Settings → Rules** has one table. Each row shows **From** (an app, or *Any app*), **Links to** (a site, or *Any website*), the browser it **Opens in**, and a checkbox to turn the rule off without deleting it. Use **+**, **−** and **Edit…** under the table to change the rules.

The table is sorted for you in the order the rules are checked (see [How it decides](#how-it-decides)): more specific rules come first, and the rules for a site and its subdomains are kept together. The first row from the top that matches a link is the rule that's used. The last row, **Any app · Any website**, is your fallback browser: you can change it there or in [General settings](#general-settings).

Click **+** to add a rule:

<p align="center"><img src="docs/images/rule-editor.png" width="560" alt="The Add Rule sheet"></p>

- **From:** **Any app**, or **App:** pick it from the searchable list of installed apps, use **Choose App…**, or use **Enter Bundle ID…** for an app that isn't installed yet.
- **Links to:** **Any website**, or **Site:** for example `example.com`. It includes subdomains such as `meet.example.com`. Leave out `*.`, `https://`, the path and the port. Upper and lower case are the same, and an international domain can be entered either way (`bücher.de` or `xn--bcher-kva.de`). A single-label name such as `localhost` is allowed.
- **Open it in:** the browser for these links.

A rule needs an app, a site or both. Links that match no rule open in the fallback browser. If several enabled rules name the same app and site, the first one in the list is used and the menu shows a warning.

You can also create a rule from a link you've just opened: in the menu, open **Recent** and choose **New Rule for ‹app›…**, **New Rule for ‹host›…** or **New Rule for ‹app› and ‹host›…** under the entry. When that rule already exists, the item is **Edit Rule…** instead. Nothing is saved until you pick a browser and click **Add** or **Save**.

### General settings

<p align="center"><img src="docs/images/settings-general.png" width="560" alt="Settings → General"></p>

- **Route links using rules:** when off, every link opens in the fallback browser, and no rules apply.
- **Fallback browser:** used for links that match no rule. It's also the last row of the Rules table.
- **Launch at Login:** starts Browser Router when you log in.
- **Show notifications on routing errors:** if a rule's browser isn't installed or fails to open, a notification offers **Open in ‹fallback›** and **Copy Link**. When notifications are off or not allowed, an alert asks instead.
- **Advanced:** *Also match apps started from a rule's app (less reliable)*, off by default (see [How it decides](#how-it-decides)).

### Diagnostics

<p align="center"><img src="docs/images/diagnostics.png" width="560" alt="Settings → Diagnostics"></p>

**Settings → Diagnostics** shows:
- **Status:** default browser, notification permission and configuration file.
- **Test Source Detection:** click **Test…**, then click a link in any app. It shows which app was detected, how, with what confidence, and which rule and browser were used. The link still opens normally.
- **Test Rules:** click **Test Rules…**, pick an app (or **Unknown sender**) and paste a URL. It shows which browser would open it and why, for example *Rule for Slack and github.com*, and names a rule that also matches but lost to a more specific one, for example *The rule for Slack was not used because a more specific rule matched*. It uses your saved rules and the same decision logic as real links, but treats the app as if it sent the link itself, so it doesn't test detection. The URL isn't opened, stored or logged, and it's cleared when you close the sheet.
- **Recent Routing Events:** this session only, newest first, up to 50.
- **Copy Diagnostic Report:** copies versions, settings, rules, browsers and recent decisions for a bug report. It contains no URLs, no hosts and no domains: a rule's site is shown as *(domain hidden)*.

## Configuration file

Settings are stored in `~/Library/Application Support/BrowserRouter/config.json`. You can edit it by hand: Browser Router notices changes, or use **Reload Configuration**.

```json
{
  "fallbackBrowserIdentifier" : "com.apple.Safari",
  "matchAncestorApplications" : false,
  "routingEnabled" : true,
  "routingRules" : [
    {
      "domain" : "meet.google.com",
      "id" : "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10",
      "isEnabled" : true,
      "targetBrowserIdentifier" : "com.google.Chrome"
    },
    {
      "domain" : "github.com",
      "id" : "3C4D5E6F-3333-4444-8555-A66677778888",
      "isEnabled" : true,
      "sourceBundleIdentifier" : "com.tinyspeck.slackmacgap",
      "targetBrowserIdentifier" : "com.microsoft.edgemac"
    },
    {
      "id" : "6F1C2D4E-1111-4222-8333-944455556666",
      "isEnabled" : true,
      "sourceBundleIdentifier" : "com.tinyspeck.slackmacgap",
      "targetBrowserIdentifier" : "org.mozilla.firefox"
    },
    {
      "id" : "0A0B0C0D-2222-4333-8444-955566667777",
      "isEnabled" : true,
      "sourceBundleIdentifier" : "com.microsoft.VSCode",
      "targetBrowserIdentifier" : "org.mozilla.firefox"
    }
  ],
  "schemaVersion" : 2,
  "showNotificationsOnRoutingErrors" : true
}
```

- **`routingRules`** is the one list of rules. Their order in the file doesn't matter: Browser Router works out the order in which they're checked. Leave out `sourceBundleIdentifier` for a rule for any app, or `domain` for a rule for any website, but not both. A key that's present but empty makes the rule invalid. A site is written as in Settings, without `https://`, `*.`, a path or a port. A rule with an empty or invalid app or site never matches, and the menu shows a warning.
- Apps and browsers are identified by **bundle ID**. To find a browser's bundle ID, use **Settings → Diagnostics → Copy Diagnostic Report** and look in its **Browsers** section. A missing rule `id` is created on the next save.
- A top-level `rules` or `domainRules` list, as in older examples, isn't used: its rules are ignored and the menu shows a warning. Put the rules in `routingRules` instead.
- **`schemaVersion`** is the file format version: 2 for Browser Router 1.1, 1 for 1.0. Keys Browser Router doesn't know are kept when it saves.
- **Read-only cases:** if the file isn't valid JSON or has a wrong value type, or if it was written by a **newer** version of Browser Router, the menu shows a warning. The app keeps working with the last good settings and **never overwrites the file**.
- **Automatic upgrades:** when a later version changes the format, it upgrades the file automatically. It first saves the original as `config.v<N>.backup.json` next to it, and never overwrites an existing backup.

## Privacy

- No network access, no telemetry, no account.
- No browsing history is stored. Recent routing events keep the **host** only (for example `example.com`), in memory, for the current session.
- Your rules, including their sites, are stored in the configuration file on your Mac, like your other settings. They're never sent anywhere.
- **Test Rules** keeps the URL you enter only while its sheet is open. It's never opened, stored, logged or copied.
- The diagnostic report contains no URLs, no hosts and no domains.
- Log messages written to the system log mark hosts as private.

## Updating

Browser Router doesn't check for updates. Watch the [Releases page](https://github.com/peakercope/browser-router/releases) for new versions.

1. Download the new `.dmg` and `.sha256` and check them as in [Install](#install), step 2.
2. Quit Browser Router from its menu.
3. Open the disk image, drag **Browser Router** onto **Applications**, choose **Replace**, and eject the disk image.
4. Open Browser Router from Applications. Because the app is not notarized, macOS blocks the new copy again: repeat [Install](#install), steps 4–6 (**Open Anyway** and Touch ID or an administrator password).

Your rules and settings, the default-browser choice, Launch at Login and the notification permission are all kept. This was tested on macOS 27.2.

**From 1.0 to 1.1:** the first time Browser Router 1.1 starts, it upgrades `config.json` to format version 2, which moves your rules from the `rules` list to a new `routingRules` list. It first saves your original file as `config.v1.backup.json` in the same folder. Your rules and settings don't change.

**Going back to 1.0:** Browser Router 1.0 opens a version 2 file read-only. The menu shows a warning, and because 1.0 doesn't read `routingRules`, **no rules apply: every link opens in the fallback browser**. The file is never overwritten. To go back completely and get your rules back:

1. Quit Browser Router.
2. In `~/Library/Application Support/BrowserRouter`, replace `config.json` with a copy of `config.v1.backup.json` renamed to `config.json`. Changes made since the upgrade are lost.
3. Install Browser Router 1.0 as in [Install](#install).

## Uninstall

1. Choose another default browser in **System Settings → Desktop & Dock → Default web browser**.
2. In Browser Router, turn off **Settings → General → Launch at Login**.
3. Quit Browser Router.
4. Delete **Browser Router** from your Applications folder.
5. Delete the settings folder `~/Library/Application Support/BrowserRouter`. In Finder, choose **Go → Go to Folder…** and paste the path.

## Build from source

You need macOS 14 or later and the **Command Line Tools** (`xcode-select --install`), with Swift 6. Xcode isn't required.

```sh
./scripts/test.sh                  # unit tests
./scripts/build.sh                 # build/Browser Router.app (this Mac's architecture) and test fixtures
./scripts/install.sh               # build and install to ~/Applications/Browser Router.app
./scripts/package.sh --snapshot    # universal app in a disk image, in dist/
```

`./scripts/build.sh release --universal` builds the arm64 + x86_64 app. `./scripts/package.sh` without `--snapshot` makes a release disk image. It only runs on a clean checkout whose commit is tagged `v<version>`.

`./scripts/e2e-matrix.sh` runs end-to-end routing tests through macOS itself, using test fixture apps instead of real browsers. Run it from Terminal.app, not from an IDE's terminal: there the IDE becomes the sender. It installs the app to `~/Applications` and temporarily replaces your `config.json`, backing it up and restoring it at the end. It doesn't change your default browser. `./scripts/perf.sh` measures latency, CPU and memory the same way.

`swift scripts/make-icon.swift <out.iconset>` regenerates the app icon.

## License

Copyright (C) 2026 peakercope

Browser Router is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It is distributed WITHOUT ANY WARRANTY; see [LICENSE](LICENSE).
