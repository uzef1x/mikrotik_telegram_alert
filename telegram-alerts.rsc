# Telegram alerts for MikroTik RouterOS 7 - installer
# Tested on RouterOS 7.25.3. On a RouterOS too old for it, it stops before changing anything.
# Safe to import again: it updates in place and keeps your bot settings and your on/off choices below.
#
#   1. Get this file onto the router (README.md shows how) and run in its terminal:
#        /import file-name=telegram-alerts.rsc
#   2. Set your bot (token and chat id from Telegram):
#        /system/script/set [find name=tg-config] source="BOT_TOKEN|CHAT_ID"
#      Within a minute you get "Telegram alerts installed".
#
# Optional (both off by default):
#   Block an IP for 1 day after 3 failed logins (test from a phone, not the computer you manage the router from):
#        /ip/firewall/filter/enable [find comment="tg-alerts: login block"]
#   Install RouterOS updates automatically, Sundays 04:10, once a version is a week old:
#        /system/scheduler/enable tg-auto-update
#        /system/routerboard/settings/set auto-upgrade=yes   (so the firmware is updated too)
# Firewall alerts: give any firewall rule log=yes and log-prefix "tg" (or "tg-NAME" to name it in the message).
# Remove everything: import telegram-alerts-uninstall.rsc
#
# Everything this adds is named tg-... (scripts, schedulers, address lists) or commented "tg-alerts".
# Router events are read from the router's log by tg-logwatch, a script that runs all the time.

:put "Installing Telegram alerts..."

# ---------- stop here, before any change, if this RouterOS lacks what the scripts use ----------
:do {
    :local p [:parse ":local c [:toid \"*0\"]; :local a [:timestamp]; :local b [:serialize to=json {\"a\"=1}]; /file/add name=x contents=y; /system/resource/hardware/find; /system/ntp/client/servers/find"]
} on-error={ :error "This RouterOS is too old for Telegram alerts - update RouterOS first. Nothing was changed." }

# ---------- remove a previous install (keeps tg-config, the device list, update state and the auto-update on/off) ----------
# The log reader stops first, so removing the rest is not reported. Older versions used log rules instead:
# there the rule that reports router changes goes first.
/system/script/job/remove [find where script=tg-logwatch]
/system/logging/remove [find where action~"^tg(alert|loginfail)\$" and regex=" by "]
/system/logging/remove [find where action~"^tg(alert|loginfail)\$"]
/system/logging/action/remove [find where name~"^tg(alert|loginfail)\$"]
/system/scheduler/remove [find where name~"^tg-" and name!="tg-auto-update"]
/system/script/remove [find where name~"^tg-" and name!="tg-config" and name!="tg-known-macs" and name!="tg-au-seen" and name!="tg-au-pending" and name!="tg-au-fwboot" and name!="tg-queue" and name!="tg-stats" and !(name~"^tg-msg-")]

# ---------- settings and state (kept in scripts that are never run, so they survive restarts) ----------
:if ([:len [/system/script/find name=tg-config]] = 0) do={
    /system/script/add name=tg-config policy=read comment="tg-alerts: your bot as BOT_TOKEN|CHAT_ID" source=""
}
:if ([:len [/system/script/find name=tg-known-macs]] = 0) do={
    :local seed ""
    :foreach l in=[/ip/dhcp-server/lease/find] do={ :set seed ($seed . [/ip/dhcp-server/lease/get $l mac-address] . "\n") }
    /system/script/add name=tg-known-macs policy=read comment="tg-alerts: devices already seen" source=$seed
}
:foreach n in={"tg-au-seen";"tg-au-pending";"tg-au-fwboot"} do={
    :if ([:len [/system/script/find name=$n]] = 0) do={ /system/script/add name=$n policy=read comment="tg-alerts: update state" source="" }
}
# Messages waiting to be sent, and the weekly counts. They are kept here, not in global variables:
# after a restart, scripts started by the log cannot see the globals of the other scripts.
# Each waiting message is its own script tg-msg-<time in ns> (see tg-notify). An older version kept them as
# lines of one script, tg-queue: move those over, in order.
:if ([:len [/system/script/find name=tg-queue]] > 0) do={
    :local q [/system/script/get [find name=tg-queue] source]
    :local base [:tonsec [:timestamp]]
    :local i 0
    :while ([:len $q] > 0) do={
        :local nl [:find $q "\n"]
        :local line $q
        :if ([:typeof $nl] = "num") do={ :set line [:pick $q 0 $nl]; :set q [:pick $q ($nl + 1) [:len $q]] } else={ :set q "" }
        :if ([:pick $line ([:len $line] - 1) [:len $line]] = "\r") do={ :set line [:pick $line 0 ([:len $line] - 1)] }
        :if ([:len $line] > 0) do={
            :local b1 [:find $line "|"]
            :if ([:typeof $b1] = "num") do={
                :local b2 [:find $line "|" $b1]
                :if ([:typeof $b2] = "num") do={ :set line ([:pick $line 0 ($b2 + 1)] . [/system/identity/get name] . ": " . [:pick $line ($b2 + 1) [:len $line]]) }
            }
            :local n ($base + $i)
            :do { :set n [:tonsec [:totime [:pick $line 0 [:find $line "|"]]]] } on-error={}
            :local done false
            :for k from=0 to=20 do={
                :if (!$done) do={
                    :onerror x in={ /system/script/add name=("tg-msg-" . ($n + $k)) policy=read comment="tg-alerts: message waiting to be sent" source=$line; :set done true } do={}
                }
            }
            :set i ($i + 1)
        }
    }
    /system/script/remove [find name=tg-queue]
}
:if ([:len [/system/script/find name=tg-sendfails]] = 0) do={
    /system/script/add name=tg-sendfails policy=read comment="tg-alerts: failed sends of the first waiting message" source=""
}
:if ([:len [/system/script/find name=tg-stats]] = 0) do={
    /system/script/add name=tg-stats policy=read comment="tg-alerts: counts for the weekly report" source=("0,0,0,0," . [/system/clock/get date])
}

# ---------- sending: queue + background sender ----------
/system/script/add name=tg-notify policy=read,write,test dont-require-permissions=yes comment="tg-alerts: queue the message in global TgMsg" source={
:global TgMsg
:global TgTest
:local msg [:tostr $TgMsg]
:if ($TgTest = true) do={ :set msg ("TEST - " . $msg) }
:local nl [:find $msg "\n"]
:while ([:typeof $nl] = "num") do={
    :set msg ([:pick $msg 0 $nl] . " " . [:pick $msg ($nl + 1) [:len $msg]])
    :set nl [:find $msg "\n"]
}
:log warning ("ALERT: " . $msg)
# Every message starts with the router's name, so alerts from several routers in one chat can be told apart.
:set msg ([/system/identity/get name] . ": " . $msg)
# Each waiting message is its own script tg-msg-<time in ns>: adding a script cannot overwrite another message,
# the way two alerts editing one shared list at the same moment could. At most 30 wait; the oldest is dropped.
:local ts [:timestamp]
:local line ([:tostr $ts] . "|" . [/system/clock/get date] . " " . [:pick [/system/clock/get time] 0 5] . "|" . $msg)
:local waiting [/system/script/find where name~"^tg-msg-"]
:if ([:len $waiting] >= 30) do={
    :local old ""
    :local oldN 0
    :foreach s in=$waiting do={
        :local nm [/system/script/get $s name]
        :local v [:tonum [:pick $nm 7 [:len $nm]]]
        :if ([:typeof $v] = "num") do={
            :if (($old = "") || ($v < $oldN)) do={ :set old $nm; :set oldN $v }
        }
    }
    :if ($old != "") do={ :do { /system/script/remove [find name=$old] } on-error={} }
}
:local n [:tonsec $ts]
:local done false
:for k from=0 to=20 do={
    :if (!$done) do={
        :onerror x in={ /system/script/add name=("tg-msg-" . ($n + $k)) policy=read comment="tg-alerts: message waiting to be sent" source=$line; :set done true } do={}
    }
}
:if (!$done) do={ :log error ("tg-alerts: could not keep a message to send: " . $msg) }
# Sent by the tg-flush schedule within a minute. One sender only, so nothing is sent twice.
}

/system/script/add name=tg-count policy=read,write,test dont-require-permissions=yes comment="tg-alerts: count an event for the weekly report (global TgCountKey)" source={
:global TgCountKey
:local id [/system/script/find name=tg-stats]
:local a [:toarray [/system/script/get $id source]]
:if ([:len $a] != 5) do={ :set a {0;0;0;0;[/system/clock/get date]} }
:local i [:find {"fail";"block";"newdev";"config"} $TgCountKey]
:if ([:typeof $i] = "num") do={
    :set ($a->$i) ([:tonum ($a->$i)] + 1)
    /system/script/set $id source=([:tostr ($a->0)] . "," . [:tostr ($a->1)] . "," . [:tostr ($a->2)] . "," . [:tostr ($a->3)] . "," . [:tostr ($a->4)])
}
}

/system/script/add name=tg-flush policy=read,write,test dont-require-permissions=yes comment="tg-alerts: send queued messages to Telegram (retried every minute)" source={
# Only the tg-flush schedule runs this, once a minute; a run takes seconds.
# State of the first waiting message is kept in tg-sendfails as "<its script name>|<refusals>|<1 if 'sending failed' was logged>":
# a scheduled script does not keep global variables from one run to the next.
# Telegram refused it (HTTP 4xx except 429): retried each minute, dropped after 10 refusals.
# Any other failure (no connection, timeout, certificate, Telegram busy): it waits, however long that takes.
# Also keeps the log reader running: if it has stopped, start it again (it then says so in a message).
# Not while the router is starting (the tg-logwatch schedule starts it then) or being installed (no schedule yet).
:if (([:len [/system/scheduler/find name=tg-logwatch]] > 0) && ([:len [/system/script/job/find where script=tg-logwatch]] = 0) && ([/system/resource/get uptime] > 2m)) do={
    :execute script="/system/script/run tg-logwatch"
}
:local cfg [/system/script/get [find name=tg-config] source]
:local bar [:find $cfg "|"]
:if ([:typeof $bar] = "num") do={
    :local token [:pick $cfg 0 $bar]
    :local chat [:pick $cfg ($bar + 1) [:len $cfg]]
    :local fid [/system/script/find name=tg-sendfails]
    :if ([:len $fid] = 0) do={
        /system/script/add name=tg-sendfails policy=read comment="tg-alerts: failed sends of the first waiting message" source=""
        :set fid [/system/script/find name=tg-sendfails]
    }
    :local more true
    :while ($more) do={
        # The oldest waiting message: scripts tg-msg-<time in ns>, each holding <timestamp>|<local date HH:MM>|<text>.
        # A message that had to wait starts with the time it happened.
        :local best ""
        :local bestN 0
        :foreach s in=[/system/script/find where name~"^tg-msg-"] do={
            :local nm [/system/script/get $s name]
            :local v [:tonum [:pick $nm 7 [:len $nm]]]
            :if ([:typeof $v] = "num") do={
                :if (($best = "") || ($v < $bestN)) do={ :set best $nm; :set bestN $v }
            }
        }
        :if ($best = "") do={ :set more false } else={
            :local line [/system/script/get [find name=$best] source]
            :if ([:pick $line ([:len $line] - 1) [:len $line]] = "\n") do={ :set line [:pick $line 0 ([:len $line] - 1)] }
            :if ([:pick $line ([:len $line] - 1) [:len $line]] = "\r") do={ :set line [:pick $line 0 ([:len $line] - 1)] }
            :local text $line
            :local b1 [:find $line "|"]
            :local b2
            :local key $best
            :if ([:typeof $b1] = "num") do={ :set b2 [:find $line "|" $b1] }
            :if ([:typeof $b2] = "num") do={
                :set text [:pick $line ($b2 + 1) [:len $line]]
                :do {
                    :if (([:timestamp] - [:totime [:pick $line 0 $b1]]) > 3m) do={ :set text ("(" . [:pick $line ($b1 + 1) $b2] . ") " . $text) }
                } on-error={}
            }
            :local drop false
            :if ([:len $text] = 0) do={ :set drop true } else={
                :local data [:serialize to=json {"chat_id"=$chat; "text"=$text}]
                :local err ""
                :onerror e in={
                    /tool/fetch url=("https://api.telegram.org/bot" . $token . "/sendMessage") http-method=post http-header-field="Content-Type: application/json" http-data=$data check-certificate=yes output=none
                } do={ :set err [:tostr $e] }
                :if ([:len $err] = 0) do={
                    :set drop true
                } else={
                    :set more false
                    # Telegram's answer code, if it answered: "Status 403, Forbidden" or "ERROR parsing http: 401 ...".
                    :local code ""
                    :local p [:find $err "Status "]
                    :if ([:typeof $p] = "num") do={ :set code [:pick $err ($p + 7) ($p + 10)] } else={
                        :set p [:find $err "http: "]
                        :if ([:typeof $p] = "num") do={ :set code [:pick $err ($p + 6) ($p + 9)] }
                    }
                    :local fails 0
                    :local said 0
                    :local fs [/system/script/get $fid source]
                    :local fb [:find $fs "|"]
                    :if ([:typeof $fb] = "num") do={
                        :if ([:pick $fs 0 $fb] = $key) do={
                            :local rest [:pick $fs ($fb + 1) [:len $fs]]
                            :local fb2 [:find $rest "|"]
                            :if ([:typeof $fb2] = "num") do={
                                :if ([:pick $rest ($fb2 + 1) [:len $rest]] = "1") do={ :set said 1 }
                                :set rest [:pick $rest 0 $fb2]
                            }
                            :local n [:tonum $rest]
                            :if ([:typeof $n] = "num") do={ :set fails $n }
                        }
                    }
                    :if (($code ~ "^4[0-9][0-9]\$") && ($code != "429")) do={
                        :set fails ($fails + 1)
                        :if ($fails = 1) do={ :log warning ("tg-alerts: Telegram refused a message (error " . $code . ")") }
                        :if ($fails >= 10) do={
                            :log error ("tg-alerts: dropped a message Telegram kept refusing (error " . $code . "): " . $text)
                            :set drop true
                        }
                    } else={
                        :if ($said = 0) do={
                            :local why $err
                            :if ([:pick $why 0 9] = "failure: ") do={ :set why [:pick $why 9 [:len $why]] }
                            :local pp [:find $why " (/tool/fetch"]
                            :if ([:typeof $pp] = "num") do={ :set why [:pick $why 0 $pp] }
                            :log warning ("tg-alerts: sending failed (" . $why . ") - messages wait and are retried every minute")
                            :set said 1
                        }
                    }
                    # Written only when something changed, so a long outage does not rewrite it every minute.
                    :local st ($key . "|" . $fails . "|" . $said)
                    :if ((!$drop) && ($st != $fs)) do={ /system/script/set $fid source=$st }
                }
            }
            :if ($drop) do={
                :do { /system/script/remove [find name=$best] } on-error={}
                # Never send the same message again if it could not be removed.
                :if ([:len [/system/script/find name=$best]] > 0) do={ :set more false }
            }
        }
    }
}
}

# ---------- failed logins (optional 1-day block after 3 failures) ----------
/system/script/add name=tg-login-failure policy=read,write,test dont-require-permissions=yes comment="tg-alerts: failed login alert and optional block" source={
:global TgLogMsg
:local message [:tostr $TgLogMsg]
:global TgCountKey "fail"
/system/script/run tg-count
:local at [:find $message " from "]
:while ([:typeof [:find $message " from " $at]] = "num") do={
    :set at [:find $message " from " $at]
}
:local ip [:pick $message ($at + 6) [:find $message " via " $at]]
# "login failure for user X from IP via web" -> "X from IP (web interface)"
:local who $message
:local fu [:find $message "for user "]
:if ([:typeof $fu] = "num") do={
    :local via [:pick $message ([:find $message " via " $at] + 5) [:len $message]]
    :if ($via = "web") do={ :set via "web interface" }
    :if ($via ~ "api") do={ :set via "API" }
    :if ($via = "ssh") do={ :set via "SSH" }
    :if ($via = "winbox") do={ :set via "Winbox" }
    :set who ([:pick $message ($fu + 9) $at] . " from " . $ip . " (" . $via . ")")
}
:local blockOn false
:local fw [/ip/firewall/filter/find where comment="tg-alerts: login block"]
:if ([:len $fw] > 0) do={ :if (![/ip/firewall/filter/get ($fw->0) disabled]) do={ :set blockOn true } }
:do {
    :if ([:len [/ip/firewall/address-list/find list=tg-login-blocked address=$ip]] = 0) do={
        :global TgMsg ("Failed router login: " . $who . ".")
        :if ($blockOn) do={
            :if ([:len [/ip/firewall/address-list/find list=tg-login-fail2 address=$ip]] > 0) do={
                /ip/firewall/address-list/remove [/ip/firewall/address-list/find list=tg-login-fail1 address=$ip]
                /ip/firewall/address-list/remove [/ip/firewall/address-list/find list=tg-login-fail2 address=$ip]
                /ip/firewall/address-list/add list=tg-login-blocked address=$ip timeout=1d comment="tg-alerts: 3 failed logins"
                :set TgCountKey "block"
                /system/script/run tg-count
                :set TgMsg ("Blocked " . $ip . " for 1 day after 3 failed logins.")
            } else={
                :if ([:len [/ip/firewall/address-list/find list=tg-login-fail1 address=$ip]] > 0) do={
                    /ip/firewall/address-list/add list=tg-login-fail2 address=$ip timeout=1h
                } else={
                    /ip/firewall/address-list/add list=tg-login-fail1 address=$ip timeout=1h
                }
            }
        }
        /system/script/run tg-notify
    }
} on-error={
    :global TgMsg ("Failed router login: " . $who . ".")
    /system/script/run tg-notify
}
}

# ---------- new devices (called by the DHCP server's lease-script) ----------
/system/script/add name=tg-new-device policy=read,write,test comment="tg-alerts: alert when an unknown device gets an address" source={
:global TgLeaseMac
:local mac [:tostr $TgLeaseMac]
:local id [/system/script/find name=tg-known-macs]
:local known [/system/script/get $id source]
:if (([:len $mac] > 0) && ([:typeof [:find $known $mac]] = "nil")) do={
    /system/script/set $id source=($known . $mac . "\n")
    :global TgCountKey "newdev"
    /system/script/run tg-count
    :local name "unnamed device"
    :local ip ""
    :local l [/ip/dhcp-server/lease/find where mac-address=$mac]
    :if ([:len $l] > 0) do={
        :set ip (", " . [/ip/dhcp-server/lease/get ($l->0) address])
        :local h [:tostr [/ip/dhcp-server/lease/get ($l->0) host-name]]
        :if ([:len $h] > 0) do={ :set name $h }
    }
    :global TgMsg ("New device joined: " . $name . $ip . " (MAC " . $mac . ").")
    /system/script/run tg-notify
}
}

# ---------- log events: cables, logins, SSH keys, router changes ----------
/system/script/add name=tg-log-alert policy=read,write,test dont-require-permissions=yes comment="tg-alerts: turns log entries into alerts (handed over by tg-logwatch)" source={
:global TgLogMsg
:global TgLogTopics
:local m [:tostr $TgLogMsg]
:local tp [:tostr $TgLogTopics]
:local out ""
# Cable: "ether5 link up (speed 1G, full duplex)" / "ether5 link down"
:local ifc ""
:if ($m ~ "^[^ ]+ link (up|down)") do={ :set ifc [:pick $m 0 [:find $m " "]] }
:local isEth false
:if ([:len $ifc] > 0) do={ :do { :set isEth ([/interface/get [find name=$ifc] type] = "ether") } on-error={} }
:if ($isEth) do={
    :local port $ifc
    :if ($ifc ~ "^ether[0-9]+\$") do={ :set port ("port " . [:pick $ifc 5 [:len $ifc]]) }
    :if ($ifc ~ "^sfp[0-9]*\$") do={ :set port "SFP port" }
    :do { :if ([:len [/interface/list/member/find where list=WAN and interface=$ifc]] > 0) do={ :set port ($port . " (internet)") } } on-error={}
    :if ($m ~ "link up") do={
        :local sp ""
        :local s [:find $m "speed "]
        :if ([:typeof $s] = "num") do={
            :local e [:find $m "," $s]
            :if ([:typeof $e] != "num") do={ :set e [:find $m ")" $s] }
            :if ([:typeof $e] = "num") do={ :set sp (" (" . [:pick $m ($s + 6) $e] . "bps)") }
        }
        :set out ("Cable plugged in: " . $port . $sp . ".")
    } else={
        :set out ("Cable unplugged: " . $port . ".")
    }
}
# Login: "user X logged in from IP via web" (also ssh, winbox, api)
:if (($out = "") && ($m ~ "^user .+ logged in from .+ via ")) do={
    :local f [:find $m " logged in from "]
    :local v [:find $m " via " $f]
    :local via [:pick $m ($v + 5) [:len $m]]
    :if ($via = "web") do={ :set via "web interface" }
    :if ($via ~ "api") do={ :set via "API" }
    :if ($via = "winbox") do={ :set via "Winbox" }
    :if ($via = "ssh") do={ :set via "SSH" }
    :set out ("Router login: " . [:pick $m 5 $f] . " from " . [:pick $m ($f + 16) $v] . " (" . $via . ").")
}
# SSH key added: "256bit public key imported, owner=NAME, fingerprint=..."
:if (($out = "") && ($tp ~ "ssh") && ($m ~ "^[0-9]+bit public key imported")) do={
    :set out "SSH key added."
    :local s [:find $m "owner="]
    :if ([:typeof $s] = "num") do={
        :local e [:find $m "," $s]
        :if ([:typeof $e] != "num") do={ :set e [:len $m] }
        :set out ("SSH key added: " . [:pick $m ($s + 6) $e] . ".")
    }
}
# Firewall: your own rules with log=yes and log-prefix "tg" (or "tg-NAME" to name the rule), e.g.
#   "tg-ssh input: in:ether1 out:(unknown 0), connection-state:new src-mac ..., proto TCP (SYN), 1.2.3.4:5555->5.6.7.8:22, len 60"
# One message per source address an hour, at most 20 addresses an hour (kept in the script tg-fw-seen).
:if (($out = "") && ($tp ~ "firewall") && ($m ~ "^tg[ -]")) do={
    :local sp [:find $m " "]
    :local label ""
    :if ([:pick $m 2 3] = "-") do={ :set label (" (" . [:pick $m 3 $sp] . ")") }
    :local inif ""
    :local i [:find $m " in:"]
    :if ([:typeof $i] = "num") do={
        :local ie [:find $m " " ($i + 3)]
        :if ([:typeof $ie] = "num") do={ :set inif [:pick $m ($i + 4) $ie] }
        :if ([:pick $inif 0 1] = "(") do={ :set inif "" }
    }
    :local proto ""
    :local src ""
    :local port ""
    :local p [:find $m ", proto "]
    :if ([:typeof $p] = "num") do={
        :local pe [:find $m " " ($p + 7)]
        :local pc [:find $m "," ($p + 7)]
        :if ([:typeof $pe] != "num") do={ :set pe $pc }
        :if (([:typeof $pc] = "num") && ($pc < $pe)) do={ :set pe $pc }
        :if ([:typeof $pe] = "num") do={ :set proto [:pick $m ($p + 8) $pe] }
        :local a [:find $m "->" $p]
        :if ([:typeof $a] = "num") do={
            :local s $p
            :local n [:find $m ", " $s]
            :while (([:typeof $n] = "num") && ($n < $a)) do={ :set s $n; :set n [:find $m ", " $s] }
            :set src [:pick $m ($s + 2) $a]
            :local de [:find $m "," $a]
            :if ([:typeof $de] != "num") do={ :set de [:len $m] }
            :local dst [:pick $m ($a + 2) $de]
            # "1.2.3.4:5555" has a port; "[2001:db8::1]:22" too; a bare IPv6 address has none.
            :if ([:pick $src 0 1] = "[") do={
                :set src [:pick $src 1 [:find $src "]"]]
            } else={
                :local c1 [:find $src ":"]
                :if (([:typeof $c1] = "num") && ([:typeof [:find $src ":" $c1]] != "num")) do={ :set src [:pick $src 0 $c1] }
            }
            :if ([:pick $dst 0 1] = "[") do={
                :local rb [:find $dst "]:"]
                :if ([:typeof $rb] = "num") do={ :set port [:pick $dst ($rb + 2) [:len $dst]] }
            } else={
                :local c1 [:find $dst ":"]
                :if (([:typeof $c1] = "num") && ([:typeof [:find $dst ":" $c1]] != "num")) do={ :set port [:pick $dst ($c1 + 1) [:len $dst]] }
            }
        }
    }
    :local text ("Firewall" . $label . ": " . [:pick $m ($sp + 1) [:len $m]])
    :if ([:len $text] > 120) do={ :set text ([:pick $text 0 117] . "...") }
    :if (([:len $proto] > 0) && ([:len $src] > 0)) do={
        :set text ("Firewall" . $label . ": " . $proto . " from " . $src)
        :if ([:len $port] > 0) do={ :set text ($text . " to port " . $port) }
        :if ([:len $inif] > 0) do={ :set text ($text . " on " . $inif) }
        :set text ($text . ".")
    }
    :local key $src
    :if ([:len $key] = 0) do={ :set key $label }
    :local fid [/system/script/find name=tg-fw-seen]
    :if ([:len $fid] = 0) do={
        /system/script/add name=tg-fw-seen policy=read comment="tg-alerts: firewall alerts sent in the last hour" source=""
        :set fid [/system/script/find name=tg-fw-seen]
    }
    :local now [:timestamp]
    :local rest [/system/script/get $fid source]
    :local keep ""
    :local cnt 0
    :local dup false
    :local e [:find $rest "\n"]
    :while ([:typeof $e] = "num") do={
        :local ln [:pick $rest 0 $e]
        :local b [:find $ln "|"]
        :if ([:typeof $b] = "num") do={
            :local t 0s
            :do { :set t [:totime [:pick $ln 0 $b]] } on-error={}
            :if (($now - $t) < 1h) do={
                :set keep ($keep . $ln . "\n")
                :set cnt ($cnt + 1)
                :if ([:pick $ln ($b + 1) [:len $ln]] = $key) do={ :set dup true }
            }
        }
        :set rest [:pick $rest ($e + 1) [:len $rest]]
        :set e [:find $rest "\n"]
    }
    :if ((!$dup) && ($cnt < 20)) do={
        /system/script/set $fid source=($keep . [:tostr $now] . "|" . $key . "\n")
        :set out $text
    }
}
# Router changes: "<what> by <how>:<user>@<ip>/... (<command>)" -> "Router change: <what> (by <user> from <ip>)."
:if (($out = "") && ($tp ~ "system") && ($m ~ " by ")) do={
    :local by [:find $m " by "]
    :local what [:pick $m 0 $by]
    # Who: "<how>:<user>@<ip>/..." for a person; "script:X/...", "scheduler:X/...", "dhcp-lease/..." for the router itself.
    :local who [:pick $m ($by + 4) [:len $m]]
    :local p [:find $who " ("]
    :if ([:typeof $p] = "num") do={ :set who [:pick $who 0 $p] }
    :local person ([:typeof [:find $who "@"]] = "num")
    # Every change a person makes is reported, also changes to these alerts. Skipped: what the alert scripts
    # write themselves, and restarts (they get their own message).
    :local skip false
    :if ($who ~ "script:tg-") do={ :set skip true }
    :if ((!$person) && ($m ~ "name=tg-msg-")) do={ :set skip true }
    :if ((!$person) && ($m ~ "/system script set (tg-config|tg-known-macs|tg-au-seen|tg-au-pending|tg-au-fwboot|tg-queue|tg-stats|tg-sendfails|tg-fw-seen|tg-usb-known) ")) do={ :set skip true }
    :if ($m ~ "^[Rr]outer (was )?rebooted") do={ :set skip true }
    # A long log entry continues on extra lines (script text with \ escapes). Those are not changes.
    :if ([:typeof [:find $what "\\"]] = "num") do={ :set skip true }
    :if (!$skip) do={
        :local at [:find $who "@"]
        :if ([:typeof $at] = "num") do={
            :local c -1
            :local q [:find $who ":"]
            :local go true
            :while ($go) do={
                :set go false
                :if ([:typeof $q] = "num") do={
                    :if ($q < $at) do={ :set c $q; :set q [:find $who ":" $q]; :set go true }
                }
            }
            :local ip [:pick $who ($at + 1) [:len $who]]
            :local sl [:find $ip "/"]
            :if ([:typeof $sl] = "num") do={ :set ip [:pick $ip 0 $sl] }
            :set who ([:pick $who ($c + 1) $at] . " from " . $ip)
        } else={
            :local sl [:find $who "/"]
            :if ([:typeof $sl] = "num") do={ :set who [:pick $who 0 $sl] }
        }
        # RouterOS logs "()" instead of the command both when a password or other secret is set and when a
        # setting is cleared, so the message does not say which.
        :set out ("Router change: " . $what)
        :if ($what ~ "^user .+ added\$") do={ :set out ("New router user: " . [:pick $what 5 ([:len $what] - 6)]) }
        :if ($what ~ "^user .+ removed\$") do={ :set out ("Router user removed: " . [:pick $what 5 ([:len $what] - 8)]) }
        :if ($what ~ "^user .+ changed\$") do={
            :set out ("Router user changed: " . [:pick $what 5 ([:len $what] - 8)])
        }
        :if ($what ~ "ssh-key removed") do={ :set out "SSH key removed" }
        :set out ($out . " (by " . $who . ").")
        :global TgCountKey "config"
        /system/script/run tg-count
    }
}
:if ($out != "") do={
    :global TgMsg $out
    /system/script/run tg-notify
}
}

# ---------- log reader: hands every new log entry to the alert scripts ----------
/system/script/add name=tg-logwatch policy=read,write,test dont-require-permissions=yes comment="tg-alerts: reads every new log entry (runs all the time)" source={
# RouterOS's own logging actions skip log entries while their script is still busy with an earlier one, so of
# several changes made at once only the first was reported. This reads the log itself, every entry in turn.
# Log entries are numbered one after another (*0, *1, ... from each restart). Asking for the next number takes
# about 1 ms, so it asks every second. Once a minute it also looks at the whole log, for gaps.
:global TgLogStart
:global TgMsg
:local hex do={
    :local d "0123456789ABCDEF"
    :local n [:tonum $1]
    :local s ""
    :if ($n <= 0) do={ :return "0" }
    :while ($n > 0) do={
        :set s ([:pick $d ($n % 16)] . $s)
        :set n ($n / 16)
    }
    :return $s
}
:local num do={ :local s [:tostr $1]; :return [:tonum ("0x" . [:pick $s 1 [:len $s]])] }
# Which entries go to which alert script (topics and text, as RouterOS writes them).
:local handle do={
    :global TgLogMsg
    :global TgLogTopics
    :local t (";" . $tp . ";")
    :local run ""
    :if (([:typeof [:find $t ";critical;"]] = "num") && ($m ~ "^login failure")) do={ :set run "tg-login-failure" }
    :if (([:typeof [:find $t ";interface;"]] = "num") && ($m ~ "link (up|down)")) do={ :set run "tg-log-alert" }
    :if (([:typeof [:find $t ";account;"]] = "num") && ($m ~ "logged in from")) do={ :set run "tg-log-alert" }
    :if (([:typeof [:find $t ";ssh;"]] = "num") && ($m ~ "^[0-9]+bit public key imported")) do={ :set run "tg-log-alert" }
    :if (([:typeof [:find $t ";firewall;"]] = "num") && ($m ~ "^tg[ -]")) do={ :set run "tg-log-alert" }
    :if (([:typeof [:find $t ";system;"]] = "num") && ([:typeof [:find $t ";info;"]] = "num") && ([:typeof [:find $t ";account;"]] != "num") && ($m ~ " by ")) do={ :set run "tg-log-alert" }
    :if ($run != "") do={
        :set TgLogMsg $m
        :set TgLogTopics $tp
        :onerror e in={ /system/script/run $run } do={ :log error ("tg-alerts: could not check a log entry: " . $e) }
    }
}
:local go true
:local last -1
:local start [:tostr $TgLogStart]
:set TgLogStart ""
:if ([:len $start] > 0) do={
    # Started by the installer: from the first entry after the install.
    :set last [:tonum $start]
} else={
    :if ([/system/resource/get uptime] > 2m) do={
        # Started again by tg-flush after it had stopped. Wait, so that a reader started at the same moment
        # by the installer is the one that stays.
        :delay 2s
        :if ([:len [/system/script/job/find where script=tg-logwatch]] > 1) do={ :set go false } else={
            :local L [/log/find]
            :if ([:len $L] > 0) do={ :set last [$num ($L->([:len $L] - 1))] }
            :set TgMsg "Alerts had stopped and were started again. Router events of the minute before may be missing."
            /system/script/run tg-notify
        }
    }
    # After a restart: from the first entry since the start.
}
:local tick 0
:while ($go) do={
    :local more true
    :while ($more) do={
        :local id [:toid ("*" . [$hex ($last + 1)])]
        :local m ""
        :local tp ""
        :local ok false
        # A number not used yet does not fail: it reads as an entry without topics. Every real entry has topics.
        :onerror e in={
            :set tp [:tostr [/log/get $id topics]]
            :if ([:len $tp] > 0) do={
                :set m [/log/get $id message]
                :set ok true
            }
        } do={}
        :if ($ok) do={
            :set last ($last + 1)
            $handle m=$m tp=$tp
        } else={
            :set more false
        }
    }
    :set tick ($tick + 1)
    :if ($tick >= 60) do={
        :set tick 0
        :onerror e in={
            :local L [/log/find]
            :local n [:len $L]
            :if ($n > 0) do={
                :local oldest [$num ($L->0)]
                :local newest [$num ($L->($n - 1))]
                # The log was started again from *0: read it from its start.
                :if ($newest < $last) do={ :set last ($oldest - 1) }
                :if ($oldest > ($last + 1)) do={
                    :set TgMsg (($oldest - $last - 1) . " router log entries were not checked: they came faster than the router's log keeps them.")
                    /system/script/run tg-notify
                    :set last ($oldest - 1)
                }
                # Entries after a skipped number: read them from the list.
                :if ($newest > $last) do={
                    :local i $n
                    :local back true
                    :while ($back) do={
                        :if ($i = 0) do={ :set back false } else={
                            :if ([$num ($L->($i - 1))] > $last) do={ :set i ($i - 1) } else={ :set back false }
                        }
                    }
                    :for k from=$i to=($n - 1) do={
                        :local e2 ($L->$k)
                        :onerror x in={ $handle m=[/log/get $e2 message] tp=[:tostr [/log/get $e2 topics]] } do={}
                        :set last [$num $e2]
                    }
                }
            }
        } do={ :log error ("tg-alerts: log check failed: " . $e) }
    }
    :delay 1s
}
}

# ---------- USB devices: compare the hardware list every minute ----------
/system/script/add name=tg-usb-watch policy=read,write,test comment="tg-alerts: USB device plugged in / removed" source={
# The devices seen last time are kept in the script tg-usb-known: a scheduled script does not keep
# global variables from one run to the next.
:local now ""
:foreach h in=[/system/resource/hardware/find where type=usb] do={
    :local n [/system/resource/hardware/get $h name]
    :if (!($n ~ "Host Controller")) do={
        :set now ($now . [/system/resource/hardware/get $h vendor] . " " . $n . " [" . [/system/resource/hardware/get $h device-path] . "]\n")
    }
}
:local kid [/system/script/find name=tg-usb-known]
:if ([:len $kid] = 0) do={
    /system/script/add name=tg-usb-known policy=read comment="tg-alerts: USB devices seen last time" source=$now
} else={
    :local known [/system/script/get $kid source]
    :local s $now
    :local p [:find $s "\n"]
    :while ([:typeof $p] = "num") do={
        :local line [:pick $s 0 $p]
        :if ([:typeof [:find $known ($line . "\n")]] = "nil") do={
            :local nm $line
            :if ([:typeof [:find $line " ["]] = "num") do={ :set nm [:pick $line 0 [:find $line " ["]] }
            :global TgMsg ("USB device plugged in: " . $nm . ".")
            /system/script/run tg-notify
        }
        :set s [:pick $s ($p + 1) [:len $s]]
        :set p [:find $s "\n"]
    }
    :set s $known
    :set p [:find $s "\n"]
    :while ([:typeof $p] = "num") do={
        :local line [:pick $s 0 $p]
        :if ([:typeof [:find $now ($line . "\n")]] = "nil") do={
            :local nm $line
            :if ([:typeof [:find $line " ["]] = "num") do={ :set nm [:pick $line 0 [:find $line " ["]] }
            :global TgMsg ("USB device removed: " . $nm . ".")
            /system/script/run tg-notify
        }
        :set s [:pick $s ($p + 1) [:len $s]]
        :set p [:find $s "\n"]
    }
    :if ($known != $now) do={ /system/script/set $kid source=$now }
}
}

# ---------- heartbeat: lets the restart message say how long the router was off ----------
/system/script/add name=tg-heartbeat policy=ftp,read,write,test comment="tg-alerts: every 15 min save the 'still alive' time to tg-alive.txt" source={
:global TgAliveOK
:global TgAliveRead
:if ($TgAliveOK != true) do={
    :local st ""
    :do { :set st [/system/ntp/client/get status] } on-error={}
    :if ((($TgAliveRead = true) || ([/system/resource/get uptime] > 1h)) && ($st = "synchronized")) do={ :set TgAliveOK true }
}
:if ($TgAliveOK = true) do={
    :local line ([:tostr [:timestamp]] . "|" . [/system/clock/get date] . " " . [:pick [/system/clock/get time] 0 5])
    # Routers with a "flash" folder keep everything outside it in RAM, which a power cut erases.
    :local fn "tg-alive.txt"
    :if ([:len [/file/find where name="flash"]] > 0) do={ :set fn "flash/tg-alive.txt" }
    :local f [/file/find where name=$fn]
    :if ([:len $f] = 0) do={ /file/add name=$fn contents=$line } else={ /file/set $f contents=$line }
}
}

# ---------- "Router back online, was off for N minutes" (input: global TgBootInfo from tg-boot) ----------
/system/script/add name=tg-back-online policy=read,write,test comment="tg-alerts: restart message" source={
:global TgBootInfo
:local hbS [:tostr ($TgBootInfo->"hb")]
:local savedS [:tostr ($TgBootInfo->"saved")]
:local cause [:tostr ($TgBootInfo->"cause")]
:local synced (($TgBootInfo->"synced") = true)
:local clean (($cause ~ "rebooted by") && !($cause ~ "without proper shutdown"))
:local fmt do={
    :local m [:tonum $1]
    :if ($m < 60) do={
        :if ($m = 1) do={ :return "1 minute" }
        :return ($m . " minutes")
    }
    :if ($m < 1440) do={
        :local s (($m / 60) . " hour")
        :if (($m / 60) > 1) do={ :set s ($s . "s") }
        :if (($m % 60) = 1) do={ :set s ($s . " 1 minute") }
        :if (($m % 60) > 1) do={ :set s ($s . " " . ($m % 60) . " minutes") }
        :return $s
    }
    :local h (($m + 30) / 60)
    :local s (($h / 24) . " day")
    :if (($h / 24) > 1) do={ :set s ($s . "s") }
    :if (($h % 24) = 1) do={ :set s ($s . " 1 hour") }
    :if (($h % 24) > 1) do={ :set s ($s . " " . ($h % 24) . " hours") }
    :return $s
}
:local dur ""
:if ($synced) do={
    :local now [:timestamp]
    :local bootAt ($TgBootInfo->"boot")
    :local hbOk false
    :local hb 0s
    :local p [:find $hbS "|"]
    :if ([:typeof $p] = "num") do={
        :set hb [:totime [:pick $hbS 0 $p]]
        :set hbOk true
    }
    :local svOk ([:len $savedS] > 0)
    :local sv 0s
    :if ($svOk) do={ :set sv [:totime $savedS] }
    # A router with a battery clock starts with the right time, so its clock says nothing about when it went off.
    :if ($svOk && !$clean) do={ :if ((($bootAt - $sv) < 2m) && (($sv - $bootAt) < 2m)) do={ :set svOk false } }
    # The router went off somewhere between offLo and offHi.
    :local know false
    :local offLo 0s
    :local offHi 0s
    :if ($clean && $svOk) do={
        :set offLo $sv
        :set offHi $sv
        :set know true
    } else={
        :if ($hbOk) do={ :set offLo $hb; :set offHi ($hb + 15m); :set know true }
        :if ($svOk) do={
            :if ($know) do={
                :if ($sv > $offLo) do={ :set offLo $sv }
            } else={
                :set offLo $sv
                :set offHi $bootAt
                :set know true
            }
        }
        :if ($offHi > $bootAt) do={ :set offHi $bootAt }
        :if ($offHi < $offLo) do={ :set offHi $offLo }
    }
    :if ($know && ($offLo <= $now) && (($now - $offLo) < 365d)) do={
        :local loS [:tonum ($now - $offHi)]
        :local hiS [:tonum ($now - $offLo)]
        :if (($hiS - $loS) < 120) do={
            :local v (($hiS + 30) / 60)
            :if ($v = 0) do={ :set dur "less than a minute" } else={ :set dur [$fmt $v] }
        } else={
            # Heartbeat every 15 min: the time is given in 15-minute steps.
            :local q ((($loS + $hiS) / 2 + 450) / 900)
            :if ($q = 0) do={ :set dur "less than 15 minutes" } else={ :set dur [$fmt ($q * 15)] }
        }
    }
}
:global TgMsg "Router back online (could not tell how long it was off)."
:if ([:len $dur] > 0) do={ :set TgMsg ("Router back online, was off for " . $dur . ".") }
/system/script/run tg-notify
}

# ---------- after every restart: update result, firmware, back-online message ----------
/system/script/add name=tg-boot policy=ftp,reboot,read,write,policy,test comment="tg-alerts: runs after every restart" source={
:global TgAliveRead
:global TgAliveOK
:global TgBootInfo
# First, before anything can change them: the last heartbeat, and the clock the router restored at startup.
:local hb ""
:local fn "tg-alive.txt"
:if ([:len [/file/find where name="flash"]] > 0) do={ :set fn "flash/tg-alive.txt" }
:do { :set hb [/file/get [/file/find where name=$fn] contents] } on-error={}
:local saved ""
:do { :if ([/system/ntp/client/get status] != "synchronized") do={ :set saved [:tostr ([:timestamp] - [/system/resource/get uptime])] } } on-error={}
:set TgAliveRead true
:local pendId [/system/script/find name=tg-au-pending]
:local pend [/system/script/get $pendId source]
:local fwId [/system/script/find name=tg-au-fwboot]
:local fwFlag [/system/script/get $fwId source]
# Restarts caused by the automatic update get their own messages.
:local ours (([:typeof [:find $pend "|"]] = "num") || ($fwFlag ~ "#[12]\$"))
:local ok false
:for i from=1 to=60 do={
    :if (!$ok) do={ :do { :resolve "api.telegram.org"; :set ok true } on-error={ :delay 5s } }
}
:local cur [/system/package/get [/system/package/find name=routeros] version]
:local sep [:find $pend "|"]
:if ([:typeof $sep] = "num") do={
    :local to [:pick $pend ($sep + 1) [:len $pend]]
    /system/script/set $pendId source=""
    :if ($cur = $to) do={
        :global TgMsg ("Update done: RouterOS " . $cur . ".")
    } else={
        :global TgMsg ("Update FAILED: still RouterOS " . $cur . ". Will retry next Sunday.")
    }
    /system/script/run tg-notify
}
# Firmware, only after an automatic update and only if the router writes it itself (routerboard auto-upgrade=yes).
:if ($ours) do={
    :delay 30s
    :do {
        :local fwCur [/system/routerboard/get current-firmware]
        :local fwNew [/system/routerboard/get upgrade-firmware]
        :if ($fwCur = $fwNew) do={
            :if ([:len $fwFlag] > 0) do={
                /system/script/set $fwId source=""
                :global TgMsg "Firmware updated too. All done."
                /system/script/run tg-notify
            }
        } else={
            :if ([/system/routerboard/settings/get auto-upgrade]) do={
                :if ($fwFlag = ($fwNew . "#2")) do={
                    /system/script/set $fwId source=""
                    :global TgMsg "Firmware did not update after 2 restarts. Please check the router."
                    /system/script/run tg-notify
                } else={
                    :local n "#1"
                    :if ($fwFlag = ($fwNew . "#1")) do={ :set n "#2" }
                    /system/script/set $fwId source=($fwNew . $n)
                    :global TgMsg "Restarting once more to finish the update, back in about 2 minutes."
                    /system/script/run tg-notify
                    :local w 0
                    :while (([:len [/system/script/find where name~"^tg-msg-"]] > 0) && ($w < 90)) do={ :delay 1s; :set w ($w + 1) }
                    /system/reboot
                }
            }
        }
    } on-error={}
}
# Wait for NTP to set the clock (up to a day while offline; 30 min if the internet works but NTP doesn't).
:local synced false
:local n 0
:local online 0
:while ((!$synced) && ($n < 8640) && ($online < 180)) do={
    :local st "stopped"
    :do { :set st [/system/ntp/client/get status] } on-error={}
    :if ($st = "synchronized") do={ :set synced true } else={
        :if ($st = "stopped") do={ :set n 8640 } else={
            :do { :resolve "api.telegram.org"; :set online ($online + 1) } on-error={}
            :delay 10s
            :set n ($n + 1)
        }
    }
}
:local bootAt 0s
:if ($synced) do={
    :set bootAt ([:timestamp] - [/system/resource/get uptime])
    :set TgAliveOK true
    /system/script/run tg-heartbeat
}
:if (!$ours) do={
    :local cause ""
    :foreach e in=[/log/print as-value where message~"^[Rr]outer (was )?rebooted"] do={
        :if (($cause = "") && ([:tostr ($e->"topics")] ~ "system")) do={ :set cause ($e->"message") }
    }
    :set TgBootInfo {"hb"=$hb; "saved"=$saved; "cause"=$cause; "synced"=$synced; "boot"=$bootAt}
    /system/script/run tg-back-online
}
}

# ---------- updates ----------
/system/script/add name=tg-update-check policy=ftp,reboot,read,write,policy,test comment="tg-alerts: daily 04:00, message once per new RouterOS version" source={
:global TgTestLatest
/system/package/update/check-for-updates once
:local tries 0
:while (([/system/package/update/get status] ~ "finding out") && ($tries < 60)) do={ :delay 1s; :set tries ($tries + 1) }
:local status [/system/package/update/get status]
:local installed [/system/package/update/get installed-version]
:local latest [/system/package/update/get latest-version]
:if ([:len $TgTestLatest] > 0) do={ :set latest $TgTestLatest; :set status "New version is available" }
:if ($status = "New version is available") do={
    :local seenId [/system/script/find name=tg-au-seen]
    :local seen [/system/script/get $seenId source]
    :local seenVer ""
    :if ([:typeof [:find $seen "|"]] = "num") do={ :set seenVer [:pick $seen 0 [:find $seen "|"]] }
    :if ($seenVer != $latest) do={
        /system/script/set $seenId source=($latest . "|" . [:tostr [:timestamp]])
        :local msg ("RouterOS " . $latest . " is out (you have " . $installed . ").")
        :if (![/system/scheduler/get [find name=tg-auto-update] disabled]) do={ :set msg ($msg . " It will install automatically on a Sunday once it is a week old.") }
        :global TgMsg $msg
        /system/script/run tg-notify
    }
}
}

/system/script/add name=tg-weekly policy=read,write,test comment="tg-alerts: Sunday 04:05 weekly report" source={
:global TgTestLatest
:local sid [/system/script/find name=tg-stats]
:local a [:toarray [/system/script/get $sid source]]
:if ([:len $a] != 5) do={ :set a {0;0;0;0;"(unknown)"} }
/system/package/update/check-for-updates once
:local tries 0
:while (([/system/package/update/get status] ~ "finding out") && ($tries < 60)) do={ :delay 1s; :set tries ($tries + 1) }
:local status [/system/package/update/get status]
:local latest [/system/package/update/get latest-version]
:if ([:len $TgTestLatest] > 0) do={ :set latest $TgTestLatest; :set status "New version is available" }
:local upd "up to date"
:if ($status = "New version is available") do={ :set upd ($latest . " is available") }
:if (($status != "New version is available") && ($status != "System is already up to date")) do={ :set upd "update check failed" }
:local up [:tonum [/system/resource/get uptime]]
:local upS "less than an hour"
:if ($up >= 3600) do={ :set upS (($up / 3600) . " hours") }
:if (($up >= 3600) && ($up < 7200)) do={ :set upS "1 hour" }
:if ($up >= 86400) do={ :set upS (($up / 86400) . " days") }
:if (($up >= 86400) && ($up < 172800)) do={ :set upS "1 day" }
:global TgMsg ("Weekly report: all OK, up " . $upS . ". Since " . ($a->4) . ": failed logins " . ($a->0) . ", blocked IPs " . ($a->1) . ", new devices " . ($a->2) . ", router changes " . ($a->3) . ". RouterOS " . [/system/package/get [/system/package/find name=routeros] version] . ", " . $upd . ".")
/system/script/run tg-notify
/system/script/set $sid source=("0,0,0,0," . [/system/clock/get date])
}

/system/script/add name=tg-auto-update policy=ftp,reboot,read,write,policy,test comment="tg-alerts: Sunday 04:10, install a version that is a week old (scheduler off by default)" source={
:global TgDryRun
:global TgTestLatest
/system/package/update/check-for-updates once
:local tries 0
:while (([/system/package/update/get status] ~ "finding out") && ($tries < 60)) do={ :delay 1s; :set tries ($tries + 1) }
:local status [/system/package/update/get status]
:local installed [/system/package/update/get installed-version]
:local latest [/system/package/update/get latest-version]
:if ([:len $TgTestLatest] > 0) do={ :set latest $TgTestLatest; :set status "New version is available" }
:if ($status = "New version is available") do={
    :local seenId [/system/script/find name=tg-au-seen]
    :local seen [/system/script/get $seenId source]
    :local sep [:find $seen "|"]
    :local seenVer ""
    :local seenAt [:timestamp]
    :if ([:typeof $sep] = "num") do={
        :set seenVer [:pick $seen 0 $sep]
        :set seenAt [:totime [:pick $seen ($sep + 1) [:len $seen]]]
    }
    :if ($seenVer != $latest) do={
        /system/script/set $seenId source=($latest . "|" . [:tostr [:timestamp]])
    } else={
        :if (([:timestamp] - $seenAt) >= 7d) do={
            :if ($TgDryRun = true) do={
                :global TgMsg ("Dry run: would update RouterOS to " . $latest . " now.")
                /system/script/run tg-notify
            } else={
                :local pendId [/system/script/find name=tg-au-pending]
                /system/script/set $pendId source=($installed . "|" . $latest)
                :global TgMsg ("Updating RouterOS to " . $latest . " now, back in about 2 minutes. No \"Update done\" message within 15 minutes = something went wrong.")
                /system/script/run tg-notify
                :local w 0
                :while (([:len [/system/script/find where name~"^tg-msg-"]] > 0) && ($w < 90)) do={ :delay 1s; :set w ($w + 1) }
                :do {
                    /system/package/update/install
                } on-error={
                    /system/script/set $pendId source=""
                    :global TgMsg ("Update to " . $latest . " failed to download. Will retry next Sunday.")
                    /system/script/run tg-notify
                }
            }
        }
    }
}
}

# ---------- schedules ----------
/system/scheduler/add name=tg-flush start-time=startup interval=1m on-event=tg-flush policy=read,write,test comment="tg-alerts: send queued messages"
/system/scheduler/add name=tg-usb-watch start-time=startup interval=1m on-event=tg-usb-watch policy=read,write,test comment="tg-alerts: USB"
/system/scheduler/add name=tg-heartbeat start-time=startup interval=15m on-event=tg-heartbeat policy=ftp,read,write,test comment="tg-alerts: still-alive time"
/system/scheduler/add name=tg-boot start-time=startup on-event=tg-boot policy=ftp,reboot,read,write,policy,test comment="tg-alerts: after a restart"
/system/scheduler/add name=tg-update-check start-time=04:00:00 days=mon,tue,wed,thu,fri,sat,sun interval=0s on-event=tg-update-check policy=ftp,reboot,read,write,policy,test comment="tg-alerts: daily new-version check"
/system/scheduler/add name=tg-weekly start-time=04:05:00 days=sun interval=0s on-event=tg-weekly policy=read,write,test comment="tg-alerts: weekly report"
# Automatic updates: added switched off. Importing again keeps it on or off as it was.
:if ([:len [/system/scheduler/find name=tg-auto-update]] = 0) do={
    /system/scheduler/add name=tg-auto-update start-time=04:10:00 days=sun interval=0s on-event=tg-auto-update policy=ftp,reboot,read,write,policy,test disabled=yes comment="tg-alerts: automatic updates (enable to use)"
} else={
    /system/scheduler/set [find name=tg-auto-update] start-time=04:10:00 days=sun interval=0s on-event=tg-auto-update policy=ftp,reboot,read,write,policy,test comment="tg-alerts: automatic updates (enable to use)"
}

# ---------- optional login block: firewall rule added switched off ----------
:if ([:len [/ip/firewall/filter/find where comment="tg-alerts: login block"]] = 0) do={
    :local first [/ip/firewall/filter/find where !dynamic]
    :if ([:len $first] > 0) do={
        /ip/firewall/filter/add chain=input action=drop protocol=tcp dst-port=21,22,23,80,443,8291,8728,8729 src-address-list=tg-login-blocked disabled=yes comment="tg-alerts: login block" place-before=($first->0)
    } else={
        /ip/firewall/filter/add chain=input action=drop protocol=tcp dst-port=21,22,23,80,443,8291,8728,8729 src-address-list=tg-login-blocked disabled=yes comment="tg-alerts: login block"
    }
}

# ---------- new-device alerts: hook into DHCP servers that have no lease-script of their own ----------
:foreach s in=[/ip/dhcp-server/find] do={
    :local cur [/ip/dhcp-server/get $s lease-script]
    :if (([:len $cur] = 0) || ($cur ~ "tg-new-device")) do={
        /ip/dhcp-server/set $s lease-script=":if (\$leaseBound = \"1\") do={ :global TgLeaseMac \$leaseActMAC; /system/script/run tg-new-device }"
    } else={
        :put ("  DHCP server " . [/ip/dhcp-server/get $s name] . " already has its own lease-script - new-device alerts skipped there.")
    }
}

# ---------- clock: NTP is needed to tell how long the router was off ----------
:do {
    :if (![/system/ntp/client/get enabled]) do={
        :if ([:len [/system/ntp/client/servers/find]] = 0) do={
            /system/ntp/client/servers/add address=0.pool.ntp.org iburst=yes
            /system/ntp/client/servers/add address=1.pool.ntp.org iburst=yes
            /system/ntp/client/servers/add address=2.pool.ntp.org iburst=yes
        }
        /system/ntp/client/set enabled=yes
        :put "  Turned on NTP time sync (pool.ntp.org)."
    }
} on-error={ :put "  Could not set up NTP - the 'was off for N minutes' part will not work." }


# ---------- start ----------
:global TgAliveRead true
:global TgMsg "Telegram alerts installed."
# Who installed: from the router's log line for the last script added above, read like the change alerts do.
:do {
    :global TgMsg
    :local ids [/log/find where topics~"system" and message~"^new script added by "]
    :if ([:len $ids] > 0) do={
        :local m [/log/get ($ids->([:len $ids] - 1)) message]
        :local who [:pick $m ([:find $m " by "] + 4) [:len $m]]
        :local p [:find $who " ("]
        :if ([:typeof $p] = "num") do={ :set who [:pick $who 0 $p] }
        :local at [:find $who "@"]
        :if ([:typeof $at] = "num") do={
            :local c -1
            :local q [:find $who ":"]
            :local go true
            :while ($go) do={
                :set go false
                :if ([:typeof $q] = "num") do={
                    :if ($q < $at) do={ :set c $q; :set q [:find $who ":" $q]; :set go true }
                }
            }
            :local ip [:pick $who ($at + 1) [:len $who]]
            :local sl [:find $ip "/"]
            :if ([:typeof $sl] = "num") do={ :set ip [:pick $ip 0 $sl] }
            :set who ([:pick $who ($c + 1) $at] . " from " . $ip)
        } else={
            :local sl [:find $who "/"]
            :if ([:typeof $sl] = "num") do={ :set who [:pick $who 0 $sl] }
        }
        :if ([:len $who] > 0) do={ :set TgMsg ("Telegram alerts installed (by " . $who . ").") }
    }
} on-error={}
/system/script/run tg-notify
# ---------- start reading the log ----------
# From the first entry after this install, so its own changes are not reported one by one (the message
# above says who installed). The tg-logwatch schedule starts the reader again after each restart.
/system/scheduler/add name=tg-logwatch start-time=startup on-event=tg-logwatch policy=read,write,test comment="tg-alerts: start the log reader after a restart"
{
    :delay 1s
    :local L [/log/find]
    :local at -1
    :if ([:len $L] > 0) do={
        :local s [:tostr ($L->([:len $L] - 1))]
        :set at [:tonum ("0x" . [:pick $s 1 [:len $s]])]
    }
    :execute script=(":global TgLogStart \"" . $at . "\"; /system/script/run tg-logwatch")
}
# The alerts read the router's log: it has to keep info and error entries (RouterOS does by default).
{
    :local info false
    :local err false
    :foreach r in=[/system/logging/find where action=memory and disabled=no] do={
        :local t [:tostr [/system/logging/get $r topics]]
        :if ($t ~ "(^|;)info(;|\$)") do={ :set info true }
        :if ($t ~ "(^|;)(error|critical)(;|\$)") do={ :set err true }
    }
    :if (!$info) do={ :put "  Note: the router's log keeps no info entries, so most alerts cannot work. Fix:  /system/logging/add topics=info action=memory" }
    :if (!$err) do={ :put "  Note: the router's log keeps no error entries, so failed-login alerts cannot work. Fix:  /system/logging/add topics=error action=memory" }
}
:if ([:typeof [:find [/system/script/get [find name=tg-config] source] "|"]] = "num") do={
    :put "Done. Your bot is already set - a test message is on its way."
} else={
    :put "Done. Now set your bot:  /system/script/set [find name=tg-config] source=\"BOT_TOKEN|CHAT_ID\""
}
