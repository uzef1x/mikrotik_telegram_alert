# Telegram alerts for MikroTik - removes everything telegram-alerts.rsc added.
# Run in Terminal after uploading:  /import file-name=telegram-alerts-uninstall.rsc
# NTP time sync, if the installer turned it on, is left on.

# The log reader stops first, so removing the rest is not reported. Older versions used log rules instead:
# there the rule that reports router changes goes first.
/system/script/job/remove [find where script=tg-logwatch]
/system/logging/remove [find where action~"^tg(alert|loginfail)\$" and regex=" by "]
/system/logging/remove [find where action~"^tg(alert|loginfail)\$"]
/system/logging/action/remove [find where name~"^tg(alert|loginfail)\$"]
/system/scheduler/remove [find where name~"^tg-"]
/system/script/remove [find where name~"^tg-"]
/ip/firewall/filter/remove [find where comment="tg-alerts: login block"]
/ip/firewall/address-list/remove [find where list~"^tg-login"]
:foreach s in=[/ip/dhcp-server/find] do={
    :if ([/ip/dhcp-server/get $s lease-script] ~ "tg-new-device") do={ /ip/dhcp-server/set $s lease-script="" }
}
/file/remove [find where name="tg-alive.txt" or name="flash/tg-alive.txt"]
/system/script/environment/remove [find where name~"^Tg"]
:put "Telegram alerts removed."
