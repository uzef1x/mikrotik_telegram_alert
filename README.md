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

Your MikroTik router sends you a short Telegram message when something happens:
failed logins, logins, new devices on the network, router users, SSH keys,
any setting change, cables plugged or unplugged, USB devices, power cuts and restarts,
new RouterOS versions, a weekly report every Sunday - and hits on any of your own firewall rules you choose.

Needs **RouterOS 7.19 or newer** (tested on 7.25.3). Nothing runs on a computer: the router talks to Telegram itself.

```
+----------------------------------------------------------+
|  Your router bot                                         |
|----------------------------------------------------------|
|  MyRouter: Telegram alerts installed (by admin           |
|  from 192.168.1.10).                             09:12   |
|                                                          |
|  MyRouter: New device joined: Phone,                     |
|  192.168.1.23 (MAC AA:BB:CC:00:00:02).           18:40   |
|                                                          |
|  MyRouter: Failed router login: admin from               |
|  192.168.1.50 (Winbox).                          21:03   |
|                                                          |
|  MyRouter: Router change: system identity                |
|  changed (by admin from 192.168.1.10).           21:05   |
|                                                          |
|  MyRouter: Cable unplugged: port 1 (internet).   22:17   |
|                                                          |
|  MyRouter: Router back online, was off for 5             |
|  hours 30 minutes.                               07:31   |
|                                                          |
|  MyRouter: Weekly report: all OK, up 6 days.             |
|  Since 2026-12-13: failed logins 1, blocked IPs          |
|  0, new devices 2, router changes 3. RouterOS            |
|  7.25.3, up to date.                             04:05   |
+----------------------------------------------------------+
```

---

## The 4 steps

```
 +---------+    +---------+    +---------+    +---------+
 |    1    |    |    2    |    |    3    |    |    4    |
 | Create  |--->|  Find   |--->| Install |--->| Connect |
 | the bot |    | chat id |    |         |    | the bot |
 +---------+    +---------+    +---------+    +---------+
   Telegram       browser        router         router
```

```
+--------------------------------------------------------------+
|  ROUTER COMMANDS go into your router's terminal.             |
|  Use whatever you normally manage the router with:           |
|                                                              |
|    WinBox ............ click "New Terminal"                  |
|    WebFig ............ click "Terminal"                      |
|    SSH ............... log in - you are in the terminal      |
|                                                              |
|  Log in as an administrator (for example the "admin"         |
|  user): the installer needs full rights.                     |
|  Paste each command, press Enter, wait for it to finish.     |
+--------------------------------------------------------------+
```

---

## Step 1 - Create the bot

1. In Telegram, search for **@BotFather** and open it.
2. Send it: `/newbot`
3. It asks for a **name** (anything, e.g. `My Router`), then a **username** that ends in `bot`
   (e.g. `my_router_alerts_bot`).
4. BotFather answers with your **bot token**. It looks like this:

```
   123456:ABC-DEF1234ghIkl-zyx57W2v1u123ew11
   \_______________________________________/
                 your BOT TOKEN
```

Keep the token secret: anyone who has it can send messages as your bot.

---

## Step 2 - Find your chat id

1. Open your new bot in Telegram (BotFather's answer has a link to it) and press **Start**,
   or send it any message.
2. In any web browser, open this address, with your token in place of `BOT_TOKEN`:

```
https://api.telegram.org/botBOT_TOKEN/getUpdates
```

&nbsp;&nbsp;&nbsp;&nbsp;The word `bot` stays in front of the token, with no space. With the example token from step 1:

```
https://api.telegram.org/bot123456:ABC-DEF1234ghIkl-zyx57W2v1u123ew11/getUpdates
```

3. The page shows a block of text. Find `"chat":{"id":` - the number right after it is your **chat id**:

```
 ... "chat":{"id":123456789,"first_name":"Anna","type":"private"} ...
                 ^^^^^^^^^
                 your CHAT ID
```

&nbsp;&nbsp;&nbsp;&nbsp;Some browsers show this as a tree instead: open `result` > `0` > `message` > `chat` > `id`.<br>
&nbsp;&nbsp;&nbsp;&nbsp;If the id starts with a minus sign (a group chat), copy the minus too.<br>
&nbsp;&nbsp;&nbsp;&nbsp;The page shows only `{"ok":true,"result":[]}`? Send your bot another message and reload the page.

---

## Step 3 - Install

Router commands - paste both lines:

```
/tool/fetch check-certificate=yes url="https://raw.githubusercontent.com/uzef1x/mikrotik_telegram_alert/main/telegram-alerts.rsc"
/import file-name=telegram-alerts.rsc
```

You should see:

```
+----------------------------------------------------------------------------------+
|     status: finished                                                             |
|       code: 200                                                                  |
| ...                                                                              |
| Installing Telegram alerts...                                                    |
| Done. Now set your bot:  /system/script/set [find name=tg-config] source=...     |
| Script file loaded and executed successfully                                     |
+----------------------------------------------------------------------------------+
```

**The download fails?** Get the file onto the router another way, then run only the `/import` line:

```
+----------------------------------------------------------------------------------+
| 1. On this page open  telegram-alerts.rsc  and use the download button.          |
| 2. Copy it to the router's Files:                                                |
|      WinBox ....... drag the file into the Files window                          |
|      WebFig ....... Files, then Upload                                           |
|      SSH .......... scp telegram-alerts.rsc USER@ROUTER:                         |
+----------------------------------------------------------------------------------+
```

---

## Step 4 - Connect the bot

Router command, with **your** token and chat id from steps 1 and 2:

```
/system/script/set [find name=tg-config] source="BOT_TOKEN|CHAT_ID"
```

Keep the quotes and the `|` between them, no spaces. With the example values:

```
/system/script/set [find name=tg-config] source="123456:ABC-DEF1234ghIkl-zyx57W2v1u123ew11|123456789"
```

Within a minute your bot sends two messages. The second is the change you just made: every change
to the router is reported with who made it.

```
+----------------------------------------------------------------------------------+
| <your router name>: Telegram alerts installed (by <you> from <your computer>).   |
|                                                                                  |
| <your router name>: Router change: changed script settings                       |
| (by <you> from <your computer>).                                                 |
+----------------------------------------------------------------------------------+
```

**That's it.** From now on the router messages you by itself.

---

## Alerts from your own firewall rules (optional)

Any firewall rule can send you a message. Turn on its logging with the log prefix `tg`:

```
+----------------------------------------------------------------------------------+
| WinBox / WebFig ... open the rule > Action tab > tick "Log",                     |
|                     Log Prefix:  tg                                              |
|                                                                                  |
| Terminal .......... find the rule number:  /ip/firewall/filter/print             |
|                     then (here rule 5):                                          |
+----------------------------------------------------------------------------------+
```

```
/ip/firewall/filter/set 5 log=yes log-prefix="tg"
```

To see which rule it was, add a name after `tg-`, for example `log-prefix="tg-ssh"`:

```
+----------------------------------------------------------------------------------+
| MyRouter: Firewall (ssh): TCP from 203.0.113.7 to port 22 on ether1.             |
+----------------------------------------------------------------------------------+
```

It works the same for rules in `/ip/firewall/raw`.

* You get **one message per address an hour**, and at most 20 addresses an hour.
* **Don't use it on catch-all rules** such as "drop everything from the internet": the internet scans
  every router all day long. Use it on specific rules, like "block SSH from outside".
* Setting a log prefix replaces the one the rule had. Every logged packet is also written to the router's log.

---

## No message?

Router command - shows what the alerts logged:

```
/log/print where topics~"script" and message~"^tg-alerts"
```

```
+----------------------------------------------------------------------------------+
| tg-alerts: Telegram refused a message (error 401)     - or error 404             |
| --> The bot token is wrong. Do step 4 again with the right token.                |
|                                                                                  |
| tg-alerts: Telegram refused a message (error 400)                                |
| --> The chat id is wrong. Do step 4 again with the right chat id.                |
|                                                                                  |
| tg-alerts: Telegram refused a message (error 403)                                |
| --> The bot may not write to you. Open the bot in Telegram and press Start.      |
|                                                                                  |
| tg-alerts: sending failed (...) - messages wait and are retried every minute     |
| --> The router could not get through to Telegram; the brackets say why.          |
|     Nothing is lost: the messages go out as soon as it gets through.             |
+----------------------------------------------------------------------------------+
```

A refused message is tried once a minute and dropped after 10 tries. After a fix, send a test message:

```
/import file-name=telegram-alerts.rsc
```

> **Keep the token private.** The step 4 command is saved in the router's own log (that log line is
> not sent anywhere). The token stays in the router's settings, so `/export` output and backup files
> contain it: remove it before you share an export with anyone.

---

## Update to a newer version

Do **step 3** again. Your bot, the list of known devices and your settings stay. You see
`Done. Your bot is already set - a test message is on its way.`

---

## Remove everything

Router commands:

```
/tool/fetch check-certificate=yes url="https://raw.githubusercontent.com/uzef1x/mikrotik_telegram_alert/main/telegram-alerts-uninstall.rsc"
/import file-name=telegram-alerts-uninstall.rsc
/file/remove [find name~"^telegram-alerts"]
```

You should see `Telegram alerts removed.` Everything the installer added is gone.
