# MikroTik Telegram Alerts

```
+----------------------------------------------------------+
|                                                          |
|         M I K R O T I K   >>>   T E L E G R A M          |
|                                                          |
|              short alerts from your router,              |
|                  straight to your phone                  |
|                                                          |
+----------------------------------------------------------+
```

Short Telegram messages from your MikroTik router whenever something happens.
One file to import on the router. No computer, server or extra package needed: the router talks to Telegram directly.

**RouterOS 7** - tested on **7.25.3**.

```
+----------------------------------------------------------+
|  Your router bot                                         |
|----------------------------------------------------------|
|  Telegram alerts installed on MyRouter.          09:12   |
|                                                          |
|  New device joined: Phone, 192.168.88.23 (MAC            |
|  AA:BB:CC:00:00:02).                             18:40   |
|                                                          |
|  Failed router login: admin from 192.168.88.50           |
|  (web interface).                                21:03   |
|                                                          |
|  Router change: system identity changed (by              |
|  admin from 192.168.88.10).                      21:05   |
|                                                          |
|  Cable unplugged: port 1 (internet).             22:17   |
|                                                          |
|  Router back online, was off for 5 hours 30              |
|  minutes.                                        07:31   |
|                                                          |
|  Weekly report: all OK, up 6 days. Since                 |
|  2026-12-13: failed logins 1, blocked IPs 0,             |
|  new devices 2, router changes 3. RouterOS               |
|  7.25.3, up to date.                             04:05   |
+----------------------------------------------------------+
```

## What you get a message for

| Event | Example |
|---|---|
| Failed login (web, Winbox, API, SSH) | `Failed router login: admin from 192.168.88.50 (web interface).` |
| Login other than SSH | `Router login: admin from 192.168.88.10 (Winbox).` |
| New device on the network | `New device joined: Phone, 192.168.88.23 (MAC AA:BB:CC:00:00:02).` |
| Router users, passwords, SSH keys | `New router user: bob (by admin from 192.168.88.10).` |
| Any router setting change | `Router change: filter rule changed (by admin from 192.168.88.10).` |
| Cable plugged / unplugged | `Cable plugged in: port 1 (internet) (1Gbps).` |
| USB device plugged / removed | `USB device plugged in: <name>.` |
| Power cut or restart | `Router back online, was off for 5 hours 30 minutes.` |
| New RouterOS version | `RouterOS 7.25.3 is out (you have 7.25.2).` |
| Weekly report (Sunday 04:05) | `Weekly report: all OK, up 6 days. ...` |

A message that had to wait (for example during an internet outage) is sent later and starts with the time it happened.

## Setup

**1. Create a bot.** In Telegram, message **@BotFather**, send `/newbot`, and copy the **bot token**.

**2. Find your chat id.** Send your new bot any message, then open this in a browser (with your token):

```
https://api.telegram.org/bot<BOT_TOKEN>/getUpdates
```

Copy the number after `"chat":{"id":`

**3. Update RouterOS first.** In the router's Terminal:

```
/system/package/update/check-for-updates
```

If it says *New version is available*, run this (the router restarts):

```
/system/package/update/install
```

**4. Install.** Download [`telegram-alerts.rsc`](telegram-alerts.rsc) (or **Code > Download ZIP** on this page).
In WebFig open **Files**, upload it, then in Terminal:

```
/import file-name=telegram-alerts.rsc
```

**5. Set your bot** (your token and chat id, no spaces):

```
/system/script/set [find name=tg-config] source="BOT_TOKEN|CHAT_ID"
```

Within a minute you get **"Telegram alerts installed on <your router>."**

> **Keep your token private.** The command above, token included, is saved in the router's own log
> (that log line is not sent as an alert). The token stays in the router's settings, so `/export`
> output and backup files contain it. Remove it before you post an export anywhere.

## Optional extras (off by default)

**Block an IP for 1 day after 3 failed logins.** Test it from a phone, *not* from the computer you
manage the router from, or you lock yourself out for a day.

```
/ip/firewall/filter/enable [find comment="tg-alerts: login block"]
```

**Install RouterOS updates automatically** - Sundays 04:10, once a version is a week old,
with a message before and after:

```
/system/scheduler/enable tg-auto-update
/system/routerboard/settings/set auto-upgrade=yes
```

## Updating

Download the new `telegram-alerts.rsc` and import it again. It updates in place and keeps your bot
settings, the list of known devices, and your on/off choices above.

## No message?

* Check the token and chat id, then import `telegram-alerts.rsc` again to resend the test message.
* In **Log**, `tg-alerts: Telegram refused a message - check the bot token and chat id in tg-config`
  means Telegram did not accept the token or chat id.

## Uninstall

Upload [`telegram-alerts-uninstall.rsc`](telegram-alerts-uninstall.rsc), then:

```
/import file-name=telegram-alerts-uninstall.rsc
```

It removes everything the installer added.

## How it works

```
 +--------------------+
 | router log         |--+
 | logins, changes,   |  |
 | cables, SSH keys   |  |
 +--------------------+  |     +------------+               +----------+
 | new DHCP device    |--+---->|  tg-queue  |--- tg-flush ->| Telegram |
 +--------------------+  |     +------------+  every minute +----------+
 | schedules: boot,   |  |     kept across     retries while
 | USB, updates,      |--+     restarts        offline
 | weekly report      |
 +--------------------+
```

* **Log rules** pass logins, failed logins, cable changes, SSH keys and setting changes to the scripts
  `tg-log-alert` and `tg-login-failure`.
* The **DHCP server** reports new devices to `tg-new-device`; devices it has seen before stay quiet.
* **Messages wait in `tg-queue`**, which survives restarts and internet outages. `tg-flush` sends them
  once a minute. A message Telegram keeps refusing is dropped after 10 tries and written to the log.
* **"Was off for N minutes"** comes from a still-alive time saved every 15 minutes (`tg-alive.txt`)
  and NTP time sync, which the installer turns on if it is off.
* Everything the installer adds is named `tg-...` or commented `tg-alerts`. The two logging actions are
  `tgalert` and `tgloginfail` (RouterOS allows only letters and numbers there).

## Files

| File | What it is |
|---|---|
| [`telegram-alerts.rsc`](telegram-alerts.rsc) | The installer. Safe to import again. |
| [`telegram-alerts-uninstall.rsc`](telegram-alerts-uninstall.rsc) | Removes everything. |
