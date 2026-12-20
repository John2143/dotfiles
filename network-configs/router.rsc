# 2026-12-19 19:06:10 by RouterOS 7.24.5
# software id = 7RHC-3MMG
#
# model = RB5009UPr+S+
# serial number = HKG0AWJZPCK
/interface bridge
add admin-mac=04:F4:1C:E3:71:28 auto-mac=no comment=defconf name=bridge
/interface ethernet
set [ find default-name=ether1 ] comment="WAN: Verizon CR1000B 192.168.0.1" \
    l2mtu=1514 name=2GWAN
set [ find default-name=sfp-sfpplus1 ] comment=\
    "10G uplink to core sfp-sfpplus4" l2mtu=1514 name=10GsfpLAN
set [ find default-name=ether7 ] comment=\
    "Front driveway camera 192.168.1.66, own power" l2mtu=1514 name=cam-front
set [ find default-name=ether2 ] comment=\
    "core switch ether1: PoE power + 1G mgmt. NEVER poe-out=off" l2mtu=1514 \
    name=core-poe
set [ find default-name=ether3 ] comment="unconfirmed peer: link up, no MAC le\
    arned; flaps coincide with nas reboots" l2mtu=1514
set [ find default-name=ether6 ] comment=empty l2mtu=1514
set [ find default-name=ether4 ] comment=\
    "JetKVM 192.168.5.187 (100M link is normal)" l2mtu=1514 name=jetkvm
set [ find default-name=ether8 ] comment=\
    "pite (Raspberry Pi k3s agent) 192.168.5.9" l2mtu=1514 name=pite
set [ find default-name=ether5 ] comment=\
    "U7 Lite AP, PoE. U7 Mesh uplinks wirelessly to it" l2mtu=1514 name=\
    u7-lite
/interface wireguard
add comment="wg-platform: platform cluster" listen-port=51822 mtu=1420 name=\
    wg-platform
add comment="WireGuard remote access" listen-port=51820 mtu=1420 name=\
    wg-remote
/interface list
add comment=defconf name=WAN
add comment=defconf name=LAN
/ip pool
add name=dhcp ranges=192.168.5.50-192.168.5.254
/ip dhcp-server
add address-pool=dhcp interface=bridge name=dchp1
/ipv6 dhcp-server option
add code=23 comment="lan-dns: DHCPv6 DNS = router ULA, not Verizon" name=\
    dns-router-ula value=0xfd000001000000000000000000000001
/ipv6 pool
add name=ula-addr-pool prefix=fd00:1::/64 prefix-length=128
/routing bgp instance
add as=65001 name=bgp-instance-1 router-id=192.168.5.1 vrf=main
/routing bgp template
set default afi=ip,ipv6 as=65001
/snmp community
set [ find default=yes ] addresses=127.0.0.1/32 read-access=no
add addresses=192.168.5.9/32,192.168.5.209/32 authentication-protocol=SHA1 \
    encryption-protocol=AES name=pite security=private
/system logging action
add name=loki remote=192.168.6.25 remote-log-format=syslog src-address=\
    192.168.5.1 syslog-facility=local0 target=remote
/system script
add comment=disarmed dont-require-permissions=no name=fe-revert-pite owner=\
    admin policy=read,write,test source=":delay 6m; :if ([/system script get [\
    find name=\"fe-revert-pite\"] comment] != \"disarmed\") do={ /routing bgp \
    connection enable [find name=\"metallb-pite\"]; :log warning \"fe-revert-p\
    ite: dead-man fired, metallb-pite re-enabled\" } else={ :log info \"fe-rev\
    ert-pite: disarmed\" }"
add dont-require-permissions=no name=ingress-follow owner=admin policy=\
    read,write,test source="# ingress-follow - RouterOS script source (not an \
    /export). Installed as\
    \n# /system script \"ingress-follow\"; run every minute by the test-script\
    \_of\
    \n# /tool netwatch \"ingress-follow\" (device-mode home blocks /system sch\
    eduler).\
    \n# Points WAN 80/443 at the cluster ingress VIP: john2143.com -> router D\
    NS ->\
    \n# lan-dns -> k8s_gateway -> Gateway address -> Traefik VIP. Answers outs\
    ide\
    \n# 192.168.6.0/24 (resolve failure, or lan-dns down so the router saw the\
    \_public\
    \n# answer) keep the current target. Install/verify: argo docs/2026-10-15-\
    fungible-ingress.md.\
    \n:local ok false\
    \n:local ip\
    \n# Ask lan-dns directly: the router no longer forwards the zones for clie\
    nts, so\
    \n# a plain :resolve returns the public address and this script would stop\
    \n# following. 192.168.6.30 is lan-dns; the answer is validated below.\
    \n:do { :set ip [:resolve \"john2143.com\" server=192.168.6.30]; :set ok t\
    rue } on-error={}\
    \n:if (!\$ok) do={\
    \n  :log warning \"ingress-follow: cannot resolve john2143.com; keeping cu\
    rrent dst-nat target\"\
    \n} else={\
    \n  :if (!(\$ip in 192.168.6.0/24)) do={\
    \n    :log warning (\"ingress-follow: john2143.com resolved to \" . \$ip .\
    \_\" (outside 192.168.6.0/24); keeping current dst-nat target\")\
    \n  } else={\
    \n    :foreach c in={\"ingress http (tcp/80) -> traefik VIP (ingress-follo\
    w)\";\"ingress https (tcp/443) -> traefik VIP (ingress-follow)\"} do={\
    \n      :local ids [/ip firewall nat find comment=\$c]\
    \n      :if ([:len \$ids] != 1) do={\
    \n        :log error (\"ingress-follow: expected 1 nat rule with comment '\
    \" . \$c . \"', found \" . [:len \$ids])\
    \n      } else={\
    \n        :local cur [/ip firewall nat get (\$ids->0) to-addresses]\
    \n        :if (\$cur != [:tostr \$ip]) do={\
    \n          /ip firewall nat set (\$ids->0) to-addresses=\$ip\
    \n          :log warning (\"ingress-follow: \" . \$c . \" \" . \$cur . \" \
    -> \" . \$ip)\
    \n        }\
    \n      }\
    \n    }\
    \n  }\
    \n}\
    \n"
add dont-require-permissions=no name=lan-hairpin owner=admin policy=\
    read,write,test source="# lan-hairpin - RouterOS script source (not an /ex\
    port). Installed as\
    \n# /system script \"lan-hairpin\"; run every minute by the test-script of\
    \n# /tool netwatch \"lan-hairpin\" (device-mode home blocks /system schedu\
    ler and\
    \n# /tool fetch).\
    \n# Purpose: a LAN client that resolves a public name to the WAN address m\
    ust\
    \n# still reach the service. The CR1000B loops UDP back to this router but\
    \_not\
    \n# TCP, so every WAN dst-nat rule is mirrored for in-interface-list=LAN a\
    gainst\
    \n# address-list \"wan-public\".\
    \n# The mirrors alone are not enough: the translated target sits on the sa\
    me\
    \n# bridge as the client, so its SYN-ACK is switched straight back to the \
    client\
    \n# without crossing this router - conntrack then never rewrites the sourc\
    e back\
    \n# to the public IPv4 and the client rejects the answer. Hairpin connecti\
    ons are\
    \n# therefore connection-marked in prerouting (before dstnat, while the pr\
    e-NAT\
    \n# public destination is still visible) and src-nat'd to a dedicated addr\
    ess,\
    \n# which forces the reply through here. The service sees that address, no\
    t the\
    \n# client's.\
    \n# Mirrors are derived, never pinned: their to-addresses is copied from t\
    he WAN\
    \n# rule on every run, so ingress-follow moving the VIP moves them too.\
    \n# See argo docs/network-edge.md, section \"LAN path to the WAN address\"\
    .\
    \n\
    \n:local prefix \"lan hairpin: \"\
    \n:local snat \"192.168.5.49\"\
    \n\
    \n# 1. Keep address-list wan-public equal to the public IPv4.\
    \n:local pub \"\"\
    \n:do { :set pub [:resolve \"john2143.com\" server=1.1.1.1] } on-error={ :\
    set pub \"\" }\
    \n:if ([:len \$pub] = 0) do={\
    \n  :log warning \"lan-hairpin: could not resolve the public IPv4; leaving\
    \_wan-public unchanged\"\
    \n} else={\
    \n  :if ([:find \$pub \"192.168.\"] = 0 or [:find \$pub \"10.\"] = 0 or [:\
    find \$pub \"127.\"] = 0) do={\
    \n    :log warning (\"lan-hairpin: resolved a private address (\" . \$pub \
    . \"); leaving wan-public unchanged\")\
    \n  } else={\
    \n    :local cur [/ip firewall address-list find where list=wan-public]\
    \n    :if ([:len \$cur] = 0) do={\
    \n      /ip firewall address-list add list=wan-public address=\$pub commen\
    t=\"WAN IPv4, kept by script lan-hairpin\"\
    \n      :log warning (\"lan-hairpin: wan-public -> \" . \$pub)\
    \n    } else={\
    \n      :if ([/ip firewall address-list get (\$cur->0) address] != \$pub) \
    do={\
    \n        /ip firewall address-list set (\$cur->0) address=\$pub\
    \n        :log warning (\"lan-hairpin: wan-public -> \" . \$pub)\
    \n      }\
    \n    }\
    \n  }\
    \n}\
    \n\
    \n# 1b. Keep the hairpin SNAT plumbing in place: the dedicated source addr\
    ess,\
    \n# the prerouting connection mark, and the srcnat rule that applies it. T\
    hese\
    \n# are fixed configuration, not derived from the WAN table, but they are \
    repaired\
    \n# here so a lost address or disabled rule does not silently break every \
    mirror.\
    \n:local snatPfx (\$snat . \"/32\")\
    \n:if ([:len [/ip address find where address=\$snatPfx]] = 0) do={\
    \n  /ip address add address=\$snatPfx interface=bridge comment=\"LAN hairp\
    in SNAT source; see argo docs/network-edge.md\"\
    \n  :log warning (\"lan-hairpin: added address \" . \$snatPfx . \" on brid\
    ge\")\
    \n}\
    \n:local markCmt \"lan hairpin: mark hairpin connections\"\
    \n:local mk [/ip firewall mangle find where comment=\$markCmt]\
    \n:if ([:len \$mk] = 0) do={\
    \n  /ip firewall mangle add chain=prerouting action=mark-connection new-co\
    nnection-mark=lan-hairpin passthrough=yes in-interface-list=LAN dst-addres\
    s-list=wan-public comment=\$markCmt\
    \n  :log warning \"lan-hairpin: added the prerouting mark rule\"\
    \n} else={\
    \n  :if ([/ip firewall mangle get (\$mk->0) disabled]) do={\
    \n    /ip firewall mangle enable (\$mk->0)\
    \n    :log warning \"lan-hairpin: re-enabled the prerouting mark rule\"\
    \n  }\
    \n}\
    \n:local snatCmt \"lan hairpin: src-nat hairpin connections\"\
    \n:local sn [/ip firewall nat find where comment=\$snatCmt]\
    \n:if ([:len \$sn] = 0) do={\
    \n  /ip firewall nat add chain=srcnat action=src-nat to-addresses=\$snat c\
    onnection-mark=lan-hairpin comment=\$snatCmt\
    \n  :log warning (\"lan-hairpin: added the srcnat rule to \" . \$snat)\
    \n} else={\
    \n  :if ([/ip firewall nat get (\$sn->0) to-addresses] != \$snat) do={\
    \n    /ip firewall nat set (\$sn->0) to-addresses=\$snat\
    \n    :log warning (\"lan-hairpin: srcnat rule now -> \" . \$snat)\
    \n  }\
    \n}\
    \n\
    \n# 2. Mirror every WAN dst-nat rule into a LAN rule.\
    \n# The list names are quoted on purpose: an unquoted in-interface-list=WA\
    N in a\
    \n# find filter matches nothing (measured on 7.24.5), which would silently\
    \_create\
    \n# zero mirrors.\
    \n:foreach r in=[/ip firewall nat find where chain=dstnat in-interface-lis\
    t=\"WAN\"] do={\
    \n  :local c [/ip firewall nat get \$r comment]\
    \n  :local mc (\$prefix . \$c)\
    \n  :local ta [/ip firewall nat get \$r to-addresses]\
    \n  :local tp [/ip firewall nat get \$r to-ports]\
    \n  :local dp [/ip firewall nat get \$r dst-port]\
    \n  :local pr [/ip firewall nat get \$r protocol]\
    \n  :local hasTp false\
    \n  :if ([:typeof \$tp] = \"str\") do={ :if ([:len \$tp] > 0) do={ :set ha\
    sTp true } }\
    \n  :local m [/ip firewall nat find where comment=\$mc]\
    \n  :if ([:len \$m] = 0) do={\
    \n    :if (\$hasTp) do={\
    \n      /ip firewall nat add chain=dstnat action=dst-nat in-interface-list\
    =LAN dst-address-list=wan-public protocol=\$pr dst-port=\$dp to-addresses=\
    \$ta to-ports=\$tp comment=\$mc\
    \n    } else={\
    \n      /ip firewall nat add chain=dstnat action=dst-nat in-interface-list\
    =LAN dst-address-list=wan-public protocol=\$pr dst-port=\$dp to-addresses=\
    \$ta comment=\$mc\
    \n    }\
    \n    :log warning (\"lan-hairpin: added \" . \$mc)\
    \n  } else={\
    \n    :if ([/ip firewall nat get (\$m->0) to-addresses] != \$ta) do={\
    \n      /ip firewall nat set (\$m->0) to-addresses=\$ta\
    \n      :log warning (\"lan-hairpin: \" . \$mc . \" now -> \" . \$ta)\
    \n    }\
    \n  }\
    \n}\
    \n\
    \n# 3. Remove mirrors whose WAN rule no longer exists.\
    \n:foreach m in=[/ip firewall nat find where chain=dstnat in-interface-lis\
    t=\"LAN\"] do={\
    \n  :local c [/ip firewall nat get \$m comment]\
    \n  :if ([:find \$c \$prefix] = 0) do={\
    \n    :local src [:pick \$c [:len \$prefix] [:len \$c]]\
    \n    :if ([:len [/ip firewall nat find where comment=\$src]] = 0) do={\
    \n      /ip firewall nat remove \$m\
    \n      :log warning (\"lan-hairpin: removed stale mirror for \" . \$src)\
    \n    }\
    \n  }\
    \n}\
    \n"
add dont-require-permissions=no name=reolink-ip-refresh owner=admin policy=\
    read,write,test source="# reolink-ip-refresh - RouterOS script source (not\
    \_an /export). Installed as\
    \n# /system script \"reolink-ip-refresh\"; run every 15 minutes by the tes\
    t-script\
    \n# of /tool netwatch \"reolink-ip-refresh\" (device-mode home blocks\
    \n# /system scheduler).\
    \n# Purpose: the camera subnet 192.168.1.0/24 (NVR + cameras) is cut off f\
    rom the\
    \n# internet by the forward rule \"block camera subnet WAN egress\". The r\
    ule\
    \n# \"reolink auto-update egress\" placed just above it accepts TCP 80/443\
    \_to\
    \n# address-list \"reolink-update\", which this script rebuilds from the r\
    outer's\
    \n# DNS cache so the NVR can reach Reolink's firmware/update endpoints onl\
    y.\
    \n# The cache, not the :resolve return value, is the source: :resolve retu\
    rns one\
    \n# address, the cache holds every A record, including those of CNAME targ\
    ets\
    \n# (apis/api/cdn.reolink.com -> *.cdn.cloudflare.net). The devices resolv\
    e\
    \n# through this same cache, so they cannot pick an address missing from t\
    he list.\
    \n# p2p.reolink.com is deliberately absent: Reolink cloud/P2P stays blocke\
    d.\
    \n# Accepted trade-off: the Cloudflare addresses are shared edges, so the \
    subnet\
    \n# can reach any TCP 80/443 service on them.\
    \n\
    \n/ip firewall address-list remove [find list=reolink-update]\
    \n:local hosts {\"reolink.com\";\"www.reolink.com\";\"apis.reolink.com\";\
    \"api.reolink.com\";\"cdn.reolink.com\";\"home-cdn.reolink.us\";\"reolink.\
    us\"}\
    \n:foreach host in=\$hosts do={\
    \n  :do {\
    \n    :resolve \$host\
    \n    :foreach id in=[/ip dns cache find where name=\$host] do={\
    \n      :local typ [/ip dns cache get \$id type]\
    \n      :if (\$typ = \"A\") do={\
    \n        :local addr [/ip dns cache get \$id data]\
    \n        :if ([:len [/ip firewall address-list find where list=reolink-up\
    date address=\$addr]] = 0) do={\
    \n          /ip firewall address-list add list=reolink-update address=\$ad\
    dr comment=\$host\
    \n        }\
    \n      }\
    \n      :if (\$typ = \"CNAME\") do={\
    \n        :local target [/ip dns cache get \$id data]\
    \n        :if ([:pick \$target ([:len \$target] - 1)] = \".\") do={\
    \n          :set target [:pick \$target 0 ([:len \$target] - 1)]\
    \n        }\
    \n        :foreach id2 in=[/ip dns cache find where name=\$target] do={\
    \n          :if ([/ip dns cache get \$id2 type] = \"A\") do={\
    \n            :local addr2 [/ip dns cache get \$id2 data]\
    \n            :if ([:len [/ip firewall address-list find where list=reolin\
    k-update address=\$addr2]] = 0) do={\
    \n              /ip firewall address-list add list=reolink-update address=\
    \$addr2 comment=\$host\
    \n            }\
    \n          }\
    \n        }\
    \n      }\
    \n    }\
    \n  } on-error={\
    \n    :log warning \"reolink-ip-refresh: resolution failed for \$host\"\
    \n  }\
    \n}\
    \n"
add dont-require-permissions=no name=v6-routed-prefix-guard owner=admin \
    policy=ftp,reboot,read,write,policy,test,password,sniff,sensitive,romon \
    source="# v6-routed-prefix-guard - RouterOS script source (not an /export)\
    . Installed as\
    \n# /system script \"v6-routed-prefix-guard\"; run every minute by the tes\
    t-script of\
    \n# /tool netwatch \"v6-routed-prefix-guard\" (device-mode home blocks /sy\
    stem scheduler).\
    \n# Purpose: the LAN /64 2600:4040:25fc:8df0::/64 is advertised from a sta\
    tic\
    \n# /ipv6 nd prefix and works only while the CR1000B routes 8df0::/60 to t\
    his\
    \n# router's WAN address inside Verizon's 2600:4040:25fc:8d00::/56. If the\
    \_WAN\
    \n# address leaves that /56 (Verizon renumbered), set preferred-lifetime=0\
    s so hosts\
    \n# deprecate their 8df0:: addresses at the next RA and fall back to IPv4 \
    (there is\
    \n# no NAT66). Restores 1h when the WAN address is back. No WAN global add\
    ress\
    \n# (SLAAC gap) changes nothing. Renumber runbook: argo docs/network-edge.\
    md.\
    \n:local lanPrefix 2600:4040:25fc:8df0::/64\
    \n:local wanNet \"2600:4040:25fc:8d00:\"\
    \n:local wan \"\"\
    \n:foreach a in=[/ipv6 address find where interface=2GWAN] do={\
    \n  :local x [:tostr [/ipv6 address get \$a address]]\
    \n  :if ([:pick \$x 0 4] != \"fe80\") do={ :set wan \$x }\
    \n}\
    \n:local np [/ipv6 nd prefix find where prefix=\$lanPrefix and !dynamic]\
    \n:if ([:len \$np] != 1) do={\
    \n  :log warning (\"v6-routed-prefix-guard: expected 1 static nd prefix \"\
    \_. \$lanPrefix . \", found \" . [:len \$np])\
    \n} else={\
    \n  :if ([:len \$wan] > 0) do={\
    \n    :local want 1h\
    \n    :if ([:find \$wan \$wanNet] != 0) do={ :set want 0s }\
    \n    # get returns a str (\"1h\"); compare as time or the set (and its lo\
    g line) repeats every run\
    \n    :if ([:totime [/ipv6 nd prefix get (\$np->0) preferred-lifetime]] !=\
    \_[:totime \$want]) do={\
    \n      /ipv6 nd prefix set (\$np->0) preferred-lifetime=\$want\
    \n      :log warning (\"v6-routed-prefix-guard: WAN \" . \$wan . \" -> pre\
    ferred-lifetime \" . \$want)\
    \n    }\
    \n  }\
    \n}\
    \n"
/disk settings
set auto-media-interface=bridge auto-media-sharing=yes auto-smb-sharing=yes
/interface bridge port
add bridge=bridge comment=defconf interface=core-poe
add bridge=bridge comment=defconf interface=ether3
add bridge=bridge comment=defconf interface=jetkvm
add bridge=bridge comment=defconf interface=u7-lite
add bridge=bridge comment=defconf interface=ether6
add bridge=bridge comment=defconf interface=cam-front
add bridge=bridge comment=defconf interface=pite
add bridge=bridge comment=defconf interface=10GsfpLAN
/ip neighbor discovery-settings
set discover-interface-list=LAN
/ipv6 settings
set accept-router-advertisements=yes
/interface list member
add comment=defconf interface=bridge list=LAN
add interface=2GWAN list=WAN
/interface wireguard peers
add allowed-address=10.99.0.2/32,10.244.0.0/16 comment=\
    "2143-k8s cluster: postgres client + tunnel" interface=wg-remote name=\
    peer1 public-key="jUMIaOQP8hPqzw3t//WZrpt/WTFkRzkD18LBM27RlEE="
add allowed-address=10.97.0.11/32 comment="platform: plat-bos (wg-home)" \
    interface=wg-platform name=peer2 public-key=\
    "Pcx5CYlnS0X/n6yWIS439btizpxd1KSxmK20JnTYm0A="
add allowed-address=10.97.0.12/32 comment="platform: plat-nyc (wg-home)" \
    interface=wg-platform name=peer3 public-key=\
    "OetGVz0+8HGhUnzEu+U9/ZbVlXvRikBaLLgsmptCbmU="
/ip address
add address=192.168.0.2/24 interface=2GWAN network=192.168.0.0
add address=192.168.1.1/24 interface=bridge network=192.168.1.0
add address=192.168.88.254/24 interface=bridge network=192.168.88.0
add address=10.99.0.1/24 comment="wg-remote tunnel subnet" interface=\
    wg-remote network=10.99.0.0
add address=192.168.5.1/24 comment=defconf interface=bridge network=\
    192.168.5.0
add address=192.168.5.49 comment=\
    "LAN hairpin SNAT source; see argo docs/network-edge.md" interface=bridge \
    network=192.168.5.49
add address=10.98.0.1/24 comment="wg-platform: 10.98.0.1/24" interface=\
    wg-platform network=10.98.0.0
/ip arp
add address=192.168.5.36 interface=bridge mac-address=0C:C4:7A:BD:63:3D
/ip dhcp-client
add comment=defconf interface=2GWAN name=2GWAN
/ip dhcp-server lease
add address=192.168.1.66 client-id=1:ec:71:db:3e:2f:21 mac-address=\
    EC:71:DB:3E:2F:21 server=dchp1
add address=192.168.5.170 client-id=1:94:a9:90:6c:70:88 mac-address=\
    94:A9:90:6C:70:88 server=dchp1
add address=192.168.1.65 client-id=1:94:b3:f7:18:52:cc mac-address=\
    94:B3:F7:18:52:CC server=dchp1
add address=192.168.5.165 client-id=1:80:f1:b2:52:f0:c8 mac-address=\
    80:F1:B2:52:F0:C8 server=dchp1
add address=192.168.5.175 client-id=1:e8:4d:d0:c1:54:20 mac-address=\
    E8:4D:D0:C1:54:20 server=dchp1
add address=192.168.1.67 comment="Reolink NVR" mac-address=EC:71:DB:8B:92:93 \
    server=dchp1
add address=192.168.1.60 comment="Back yard" mac-address=78:93:C3:8E:34:9F \
    server=dchp1
add address=192.168.1.61 comment=Garage mac-address=EC:71:DB:F4:DC:49 server=\
    dchp1
add address=192.168.1.63 comment="Front porch" mac-address=EC:71:DB:89:D8:8B \
    server=dchp1
add address=192.168.1.64 comment="Front Gate" mac-address=EC:71:DB:65:58:A3 \
    server=dchp1
add address=192.168.5.127 mac-address=C8:FF:77:57:E0:3D server=dchp1
add address=192.168.5.36 comment="closet 10GbE NIC" mac-address=\
    0C:C4:7A:BD:63:3D server=dchp1
add address=192.168.5.76 comment=arch mac-address=98:B7:85:23:48:90
add address=192.168.5.9 client-id=1:dc:a6:32:25:51:6e mac-address=\
    DC:A6:32:25:51:6E server=dchp1
add address=192.168.5.209 client-id=1:c4:3d:1a:f3:e:76 comment=\
    "office k3s node (static)" mac-address=C4:3D:1A:F3:0E:76 server=dchp1
add address=192.168.5.68 client-id=1:bc:24:11:19:22:f9 comment=\
    "big k3s node (static)" mac-address=BC:24:11:19:22:F9 server=dchp1
add address=192.168.5.40 comment=np1 mac-address=BC:24:11:00:00:40 server=\
    dchp1
add address=192.168.5.41 comment=np2 mac-address=BC:24:11:00:00:41 server=\
    dchp1
add address=192.168.5.42 comment=np3 mac-address=BC:24:11:00:00:42 server=\
    dchp1
add address=192.168.5.50 comment=plat-home mac-address=BC:24:11:00:00:50 \
    server=dchp1
/ip dhcp-server network
add address=192.168.1.0/24 dns-server=192.168.5.1 gateway=192.168.1.1
add address=192.168.5.0/24 dns-server=192.168.5.1 gateway=192.168.5.1 \
    netmask=24
/ip dns
set allow-remote-requests=yes servers=1.1.1.1,1.0.0.1
/ip dns static
add address=192.168.5.1 comment=defconf name=router.lan type=A
/ip firewall address-list
add address=192.168.5.36 comment=closet list=k8s-nodes
add address=192.168.5.76 comment=arch list=k8s-nodes
add address=192.168.5.175 comment=nas list=k8s-nodes
add address=192.168.5.68 comment=big list=k8s-nodes
add address=192.168.5.9 comment=pite list=k8s-nodes
add address=192.168.5.209 comment=office list=k8s-nodes
add address=192.168.5.40 comment=np1 list=k8s-nodes
add address=192.168.5.41 comment=np2 list=k8s-nodes
add address=192.168.5.42 comment=np3 list=k8s-nodes
add address=108.56.153.222 comment="WAN IPv4, kept by script lan-hairpin" \
    list=wan-public
add address=107.20.245.223 comment=reolink.com list=reolink-update
add address=34.194.118.148 comment=reolink.com list=reolink-update
add address=104.18.25.250 comment=apis.reolink.com list=reolink-update
add address=104.18.24.250 comment=apis.reolink.com list=reolink-update
add address=104.18.31.228 comment=home-cdn.reolink.us list=reolink-update
add address=104.18.30.228 comment=home-cdn.reolink.us list=reolink-update
/ip firewall filter
add action=accept chain=forward comment="allow inter-subnet routing" \
    dst-address=192.168.0.0/16 src-address=192.168.0.0/16
add action=accept chain=input comment=\
    "defconf: accept established,related,untracked" connection-state=\
    established,related,untracked
add action=drop chain=input comment="defconf: drop invalid" connection-state=\
    invalid
add action=accept chain=input comment="defconf: accept ICMP" protocol=icmp
add action=accept chain=input comment=\
    "defconf: accept to local loopback (for CAPsMAN)" dst-address=127.0.0.1
add action=accept chain=input comment="wireguard remote access" dst-port=\
    51820 in-interface-list=WAN protocol=udp
add action=accept chain=input comment="wg: doks -> router DNS udp" dst-port=\
    53 in-interface=wg-remote protocol=udp
add action=accept chain=input comment="wg: doks -> router DNS tcp" dst-port=\
    53 in-interface=wg-remote protocol=tcp
add action=drop chain=input comment="no public postgres; log attempts" \
    dst-port=5432 in-interface-list=WAN log=yes log-prefix=pg-public-attempt \
    protocol=tcp
add action=drop chain=input comment=\
    "bgp: only k8s-nodes (argo docs/node-maintenance.md)" dst-port=179 \
    protocol=tcp src-address-list=!k8s-nodes
add action=accept chain=input comment="wireguard platform access" dst-port=\
    51821 in-interface-list=WAN protocol=udp
add action=accept chain=input comment="wireguard platform access 51822" \
    dst-port=51822 in-interface-list=WAN protocol=udp
add action=drop chain=input comment="defconf: drop all not coming from LAN" \
    in-interface-list=!LAN
add action=accept chain=forward comment="defconf: accept in ipsec policy" \
    ipsec-policy=in,ipsec
add action=accept chain=forward comment="defconf: accept out ipsec policy" \
    ipsec-policy=out,ipsec
add action=fasttrack-connection chain=forward comment="defconf: fasttrack" \
    connection-state=established,related
add action=accept chain=forward comment=\
    "defconf: accept established,related, untracked" connection-state=\
    established,related,untracked
add action=drop chain=forward comment="defconf: drop invalid" \
    connection-state=invalid
add action=drop chain=forward comment=\
    "defconf: drop all from WAN not DSTNATed" connection-nat-state=!dstnat \
    connection-state=new in-interface-list=WAN
add action=accept chain=forward comment="reolink auto-update egress" \
    dst-address-list=reolink-update dst-port=80,443 protocol=tcp src-address=\
    192.168.1.0/24
add action=drop chain=forward comment="block camera subnet WAN egress" \
    dst-address=!192.168.0.0/16 src-address=192.168.1.0/24
add action=accept chain=forward comment="wg: doks -> postgres" dst-address=\
    192.168.5.36 dst-port=5432 in-interface=wg-remote protocol=tcp
add action=accept chain=forward comment="wg: doks -> temporal" dst-address=\
    192.168.6.20 dst-port=7233 in-interface=wg-remote protocol=tcp
add action=accept chain=forward comment="wg: doks -> seaweed s3" dst-address=\
    192.168.6.31 dst-port=8333 in-interface=wg-remote protocol=tcp
add action=accept chain=forward comment="wg: doks -> mimir" dst-address=\
    192.168.6.23 dst-port=8080 protocol=tcp src-address=10.99.0.2
add action=accept chain=forward comment="wg: doks -> loki" dst-address=\
    192.168.6.24 dst-port=3100 protocol=tcp src-address=10.99.0.2
add action=accept chain=forward comment="wg: doks -> typesense" dst-address=\
    192.168.6.34 dst-port=8108 in-interface=wg-remote protocol=tcp
add action=accept chain=forward comment="wg: platform -> seaweed s3" \
    dst-address=192.168.6.31 dst-port=8333 in-interface=wg-platform protocol=\
    tcp
add action=accept chain=forward comment="wg: platform -> temporal" \
    dst-address=192.168.6.20 dst-port=7233 in-interface=wg-platform protocol=\
    tcp
add action=accept chain=forward comment="wg: platform -> typesense" \
    dst-address=192.168.6.34 dst-port=8108 in-interface=wg-platform protocol=\
    tcp
add action=drop chain=forward comment=\
    "wg: platform deny tunnel traffic not allowed above" in-interface=\
    wg-platform log=yes log-prefix=wg-platform-drop
add action=drop chain=forward comment=\
    "wg: deny tunnel traffic not allowed above" in-interface=wg-remote log=\
    yes log-prefix=wg-drop
/ip firewall mangle
add action=mark-connection chain=prerouting comment=\
    "lan hairpin: mark hairpin connections" dst-address-list=wan-public \
    in-interface-list=LAN new-connection-mark=lan-hairpin
/ip firewall nat
add action=dst-nat chain=dstnat comment="teamspeak voice (udp/9987) -> .6.15" \
    dst-port=9987 in-interface-list=WAN protocol=udp to-addresses=\
    192.168.6.15 to-ports=9987
add action=dst-nat chain=dstnat comment=\
    "teamspeak file transfer (tcp/30033) -> .6.15" dst-port=30033 \
    in-interface-list=WAN protocol=tcp to-addresses=192.168.6.15 to-ports=\
    30033
add action=dst-nat chain=dstnat comment=\
    "ingress http (tcp/80) -> traefik VIP (ingress-follow)" dst-port=80 \
    in-interface-list=WAN protocol=tcp to-addresses=192.168.6.6 to-ports=80
add action=dst-nat chain=dstnat comment=\
    "ingress https (tcp/443) -> traefik VIP (ingress-follow)" dst-port=443 \
    in-interface-list=WAN protocol=tcp to-addresses=192.168.6.6 to-ports=443
add action=masquerade chain=srcnat dst-address=!192.168.0.0/24 out-interface=\
    2GWAN
add action=dst-nat chain=dstnat comment="mail-smtp (tcp/25) -> .6.13" \
    dst-port=25 in-interface-list=WAN protocol=tcp to-addresses=192.168.6.13 \
    to-ports=25
add action=dst-nat chain=dstnat comment="mail-submission (tcp/587) -> .6.13" \
    dst-port=587 in-interface-list=WAN protocol=tcp to-addresses=192.168.6.13 \
    to-ports=587
add action=dst-nat chain=dstnat comment="mail-imaps (tcp/993) -> .6.13" \
    dst-port=993 in-interface-list=WAN protocol=tcp to-addresses=192.168.6.13 \
    to-ports=993
add action=dst-nat chain=dstnat comment=\
    "livekit dc webrtc tcp (tcp/7881) -> .5.50" dst-port=7881 \
    in-interface-list=WAN protocol=tcp to-addresses=192.168.5.50 to-ports=\
    7881
add action=dst-nat chain=dstnat comment="factorio (udp/34197) -> .6.28" \
    dst-port=34197 in-interface-list=WAN protocol=udp to-addresses=\
    192.168.6.28 to-ports=34197
add action=dst-nat chain=dstnat comment="minecraft (tcp/25565) -> .6.29" \
    dst-port=25565 in-interface-list=WAN protocol=tcp to-addresses=\
    192.168.6.29 to-ports=25565
add action=dst-nat chain=dstnat comment=\
    "rots prod gameservers (udp/36000-37999) -> .6.32" dst-port=36000-37999 \
    in-interface-list=WAN protocol=udp to-addresses=192.168.6.32
add action=dst-nat chain=dstnat comment=\
    "rots previews gameservers (udp/31000-34999) -> .6.33" dst-port=\
    31000-34999 in-interface-list=WAN protocol=udp to-addresses=192.168.6.33
add action=dst-nat chain=dstnat comment="terraria (tcp/7777) -> .6.35" \
    dst-port=7777 in-interface-list=WAN protocol=tcp to-addresses=\
    192.168.6.35 to-ports=7777
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: teamspeak voice (udp/9987) -> .6.15" dst-address-list=\
    wan-public dst-port=9987 in-interface-list=LAN protocol=udp to-addresses=\
    192.168.6.15 to-ports=9987
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: teamspeak file transfer (tcp/30033) -> .6.15" \
    dst-address-list=wan-public dst-port=30033 in-interface-list=LAN \
    protocol=tcp to-addresses=192.168.6.15 to-ports=30033
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: ingress http (tcp/80) -> traefik VIP (ingress-follow)" \
    dst-address-list=wan-public dst-port=80 in-interface-list=LAN protocol=\
    tcp to-addresses=192.168.6.6 to-ports=80
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: ingress https (tcp/443) -> traefik VIP (ingress-follow)" \
    dst-address-list=wan-public dst-port=443 in-interface-list=LAN protocol=\
    tcp to-addresses=192.168.6.6 to-ports=443
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: mail-smtp (tcp/25) -> .6.13" dst-address-list=wan-public \
    dst-port=25 in-interface-list=LAN protocol=tcp to-addresses=192.168.6.13 \
    to-ports=25
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: mail-submission (tcp/587) -> .6.13" dst-address-list=\
    wan-public dst-port=587 in-interface-list=LAN protocol=tcp to-addresses=\
    192.168.6.13 to-ports=587
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: mail-imaps (tcp/993) -> .6.13" dst-address-list=wan-public \
    dst-port=993 in-interface-list=LAN protocol=tcp to-addresses=192.168.6.13 \
    to-ports=993
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: factorio (udp/34197) -> .6.28" dst-address-list=wan-public \
    dst-port=34197 in-interface-list=LAN protocol=udp to-addresses=\
    192.168.6.28 to-ports=34197
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: minecraft (tcp/25565) -> .6.29" dst-address-list=wan-public \
    dst-port=25565 in-interface-list=LAN protocol=tcp to-addresses=\
    192.168.6.29 to-ports=25565
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: rots prod gameservers (udp/36000-37999) -> .6.32" \
    dst-address-list=wan-public dst-port=36000-37999 in-interface-list=LAN \
    protocol=udp to-addresses=192.168.6.32
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: rots previews gameservers (udp/31000-34999) -> .6.33" \
    dst-address-list=wan-public dst-port=31000-34999 in-interface-list=LAN \
    protocol=udp to-addresses=192.168.6.33
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: terraria (tcp/7777) -> .6.35" dst-address-list=wan-public \
    dst-port=7777 in-interface-list=LAN protocol=tcp to-addresses=\
    192.168.6.35 to-ports=7777
add action=src-nat chain=srcnat comment=\
    "lan hairpin: src-nat hairpin connections" connection-mark=lan-hairpin \
    to-addresses=192.168.5.49
add action=dst-nat chain=dstnat comment=\
    "livekit dc webrtc udp (udp/7882) -> .5.50" dst-port=7882 \
    in-interface-list=WAN protocol=udp to-addresses=192.168.5.50 to-ports=\
    7882
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: livekit dc webrtc tcp (tcp/7881) -> .5.50" \
    dst-address-list=wan-public dst-port=7881 in-interface-list=LAN protocol=\
    tcp to-addresses=192.168.5.50 to-ports=7881
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: livekit dc webrtc udp (udp/7882) -> .5.50" \
    dst-address-list=wan-public dst-port=7882 in-interface-list=LAN protocol=\
    udp to-addresses=192.168.5.50 to-ports=7882
add action=dst-nat chain=dstnat comment="git ssh (tcp/22) -> .6.36" dst-port=\
    22 in-interface-list=WAN protocol=tcp to-addresses=192.168.6.36 to-ports=\
    22
add action=dst-nat chain=dstnat comment="git ssh alt (tcp/2222) -> .6.36" \
    dst-port=2222 in-interface-list=WAN protocol=tcp to-addresses=\
    192.168.6.36 to-ports=2222
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: git ssh (tcp/22) -> .6.36" dst-address-list=wan-public \
    dst-port=22 in-interface-list=LAN protocol=tcp to-addresses=192.168.6.36 \
    to-ports=22
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: git ssh alt (tcp/2222) -> .6.36" dst-address-list=\
    wan-public dst-port=2222 in-interface-list=LAN protocol=tcp to-addresses=\
    192.168.6.36 to-ports=2222
add action=masquerade chain=srcnat comment="juush: home -> platform mongodb" \
    dst-address=10.97.0.0/24 out-interface=wg-platform src-address=\
    192.168.0.0/16
/ip route
add disabled=no dst-address=192.168.1.0/24 gateway=bridge routing-table=main
add blackhole comment="fail-closed: MetalLB v4 pool (unannounced VIPs drop)" \
    distance=250 dst-address=192.168.6.0/24
add blackhole comment="fail-closed: reserved nonprod v4 pool" distance=250 \
    dst-address=192.168.7.0/24
add comment="juush: platform peers" dst-address=10.97.0.0/24 gateway=\
    wg-platform
/ipv6 route
add blackhole comment="fail-closed: MetalLB v6 pool (unannounced VIPs drop)" \
    distance=250 dst-address=fd00:6::/64
add blackhole comment="fail-closed: reserved nonprod v6 pool" distance=250 \
    dst-address=fd00:7::/64
add blackhole comment=\
    "fail-closed: CR1000B-routed /60 (unassigned /64s drop)" distance=250 \
    dst-address=2600:4040:25fc:8df0::/60
/ip service
set ftp disabled=yes
set telnet disabled=yes
set reverse-proxy disabled=yes
set www disabled=yes port=8081
set api disabled=yes
set api-ssl disabled=yes
/ipv6 address
add address=fd00:1::1 interface=bridge
add address=2600:4040:25fc:8df0::1 advertise=no comment=\
    "routed /60: LAN /64 router address (advertised via static nd prefix)" \
    interface=bridge
/ipv6 dhcp-server
add dhcp-option=dns-router-ula interface=bridge name=ula-dhcp
/ipv6 dhcp-server binding
add address=fd00:1::36/128 duid=0x000448750ccae3a454a0f9f03492c0c3c4ed \
    ia-type=na iaid=2138897477 life-time=3d prefix-pool=ula-addr-pool server=\
    ula-dhcp
/ipv6 firewall address-list
add address=::/128 comment="defconf: unspecified address" list=bad_ipv6
add address=::1/128 comment="defconf: lo" list=bad_ipv6
add address=fec0::/10 comment="defconf: site-local" list=bad_ipv6
add address=::ffff:0.0.0.0/96 comment="defconf: ipv4-mapped" list=bad_ipv6
add address=::/96 comment="defconf: ipv4 compat" list=bad_ipv6
add address=100::/64 comment="defconf: discard only " list=bad_ipv6
add address=2001:db8::/32 comment="defconf: documentation" list=bad_ipv6
add address=2001:10::/28 comment="defconf: ORCHID" list=bad_ipv6
add address=3ffe::/16 comment="defconf: 6bone" list=bad_ipv6
add address=2600:4040:25fc:8df1::/64 comment="Gateway VIPs, public" list=\
    cluster-vip6
add address=fd00:6::/64 comment="Gateway VIPs, LAN" list=cluster-vip6
/ipv6 firewall filter
add action=accept chain=input comment=\
    "defconf: accept established,related,untracked" connection-state=\
    established,related,untracked
add action=drop chain=input comment="defconf: drop invalid" connection-state=\
    invalid
add action=accept chain=input comment="defconf: accept ICMPv6" protocol=\
    icmpv6
add action=accept chain=input comment="defconf: accept UDP traceroute" \
    dst-port=33434-33534 protocol=udp
add action=accept chain=input comment=\
    "defconf: accept DHCPv6-Client prefix delegation." dst-port=546 protocol=\
    udp src-address=fe80::/10
add action=accept chain=input comment="defconf: accept IKE" dst-port=500,4500 \
    protocol=udp
add action=accept chain=input comment="defconf: accept ipsec AH" protocol=\
    ipsec-ah
add action=accept chain=input comment="defconf: accept ipsec ESP" protocol=\
    ipsec-esp
add action=accept chain=input comment=\
    "defconf: accept all that matches ipsec policy" ipsec-policy=in,ipsec
add action=drop chain=input comment=\
    "defconf: drop everything else not coming from LAN" in-interface-list=\
    !LAN
add action=fasttrack-connection chain=forward comment="defconf: fasttrack6" \
    connection-state=established,related
add action=accept chain=forward comment=\
    "defconf: accept established,related,untracked" connection-state=\
    established,related,untracked
add action=accept chain=forward comment=\
    "lan -> routed service VIPs (replies return on-link)" dst-address=\
    2600:4040:25fc:8df1::/64 in-interface-list=LAN
add action=drop chain=forward comment="defconf: drop invalid" \
    connection-state=invalid
add action=drop chain=forward comment=\
    "defconf: drop packets with bad src ipv6" src-address-list=bad_ipv6
add action=drop chain=forward comment=\
    "defconf: drop packets with bad dst ipv6" dst-address-list=bad_ipv6
add action=drop chain=forward comment="defconf: rfc4890 drop hop-limit=1" \
    hop-limit=equal:1 protocol=icmpv6
add action=accept chain=forward comment="defconf: accept ICMPv6" protocol=\
    icmpv6
add action=accept chain=forward comment="defconf: accept HIP" protocol=139
add action=accept chain=forward comment="defconf: accept IKE" dst-port=\
    500,4500 protocol=udp
add action=accept chain=forward comment="defconf: accept ipsec AH" protocol=\
    ipsec-ah
add action=accept chain=forward comment="defconf: accept ipsec ESP" protocol=\
    ipsec-esp
add action=accept chain=forward comment=\
    "defconf: accept all that matches ipsec policy" ipsec-policy=in,ipsec
add action=accept chain=forward comment=\
    "v6 native: ingress http+https (tcp/80,443) -> 8df1::6" dst-address=\
    2600:4040:25fc:8df1::6/128 dst-port=80,443 in-interface-list=WAN \
    protocol=tcp
add action=accept chain=forward comment=\
    "v6 native: teamspeak voice (udp/9987) -> 8df1::15" dst-address=\
    2600:4040:25fc:8df1::15/128 dst-port=9987 in-interface-list=WAN protocol=\
    udp
add action=accept chain=forward comment=\
    "v6 native: teamspeak file transfer (tcp/30033) -> 8df1::15" dst-address=\
    2600:4040:25fc:8df1::15/128 dst-port=30033 in-interface-list=WAN \
    protocol=tcp
add action=accept chain=forward comment=\
    "v6 native: rots prod gameservers (udp/36000-37999) -> 8df1::32" \
    dst-address=2600:4040:25fc:8df1::32/128 dst-port=36000-37999 \
    in-interface-list=WAN protocol=udp
add action=reject chain=forward comment="v6 native: other ports on service VIP\
    s fail fast (wildcard-AAAA names fall back to IPv4)" dst-address=\
    2600:4040:25fc:8df1::/64 in-interface-list=WAN reject-with=\
    icmp-admin-prohibited
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=EC:71:DB:65:58:A3
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=EC:71:DB:8B:92:93
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=EC:71:DB:3E:2F:21
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=EC:71:DB:F4:DC:49
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=EC:71:DB:89:D8:8B
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=94:B3:F7:18:52:CC
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=78:93:C3:8E:34:9F
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=D0:EA:11:70:B9:EB
add action=drop chain=forward comment=\
    "block camera subnet WAN egress (v6, by MAC)" out-interface-list=WAN \
    src-mac-address=8C:ED:E1:EC:89:CA
add action=drop chain=forward comment=\
    "defconf: drop everything else not coming from LAN" in-interface-list=\
    !LAN
/ipv6 firewall mangle
add action=change-mss chain=forward comment=\
    "v6: clamp MSS to cluster VIPs (flannel-v6 MTU 1430)" dst-address-list=\
    cluster-vip6 new-mss=1360 protocol=tcp tcp-flags=syn
add action=change-mss chain=forward comment=\
    "v6: clamp MSS from cluster VIPs (flannel-v6 MTU 1430)" new-mss=1360 \
    protocol=tcp src-address-list=cluster-vip6 tcp-flags=syn
/ipv6 firewall raw
add action=drop chain=prerouting comment=\
    "anti-spoof: routed /60 never arrives from WAN" in-interface-list=WAN \
    src-address=2600:4040:25fc:8df0::/60
/ipv6 nd
set [ find default=yes ] other-configuration=yes
/ipv6 nd prefix
add comment="routed /60: LAN /64 (preferred-lifetime driven by v6-routed-prefi\
    x-guard)" interface=bridge preferred-lifetime=1h prefix=\
    2600:4040:25fc:8df0::/64 valid-lifetime=2h
/routing bfd configuration
add addresses=192.168.5.0/24 comment="metallb speakers: BFD for BGP (argo docs\
    /2026-10-15-fungible-ingress.md)" min-rx=300ms min-tx=300ms multiplier=5
/routing bgp connection
add afi=ip,ipv6 as=65001 comment="MetalLB speakers on any k8s-nodes address (a\
    rgo docs/node-maintenance.md)" connect=no disabled=no input.filter=\
    metallb-in .limit-process-routes-ipv4=1000 .limit-process-routes-ipv6=\
    1000 instance=bgp-instance-1 listen=yes local.address=192.168.5.1 .role=\
    ebgp name=metallb-speakers remote.address=192.168.5.0/24 .allowed-as=\
    metallb-as routing-table=main use-bfd=yes
/routing filter num-list
add comment="MetalLB speaker AS" list=metallb-as range=65000
/routing filter rule
add chain=metallb-in comment="metallb service /32s" rule=\
    "if (dst in 192.168.6.0/24 && dst-len == 32) { accept }"
add chain=metallb-in comment="k3s API VIP" rule=\
    "if (dst == 192.168.5.10/32) { accept }"
add chain=metallb-in comment="metallb service /128s" rule=\
    "if (dst in fd00:6::/64 && dst-len == 128) { accept }"
add chain=metallb-in comment="nonprod service /32s" rule=\
    "if (dst in 192.168.7.0/24 && dst-len == 32) { accept }"
add chain=metallb-in comment="nonprod k3s API VIP" rule=\
    "if (dst == 192.168.7.2/32) { accept }"
add chain=metallb-in comment="nonprod service /128s" rule=\
    "if (dst in fd00:7::/64 && dst-len == 128) { accept }"
add chain=metallb-in comment=\
    "metallb public service /128s (routed 8df1::/64)" rule=\
    "if (dst in 2600:4040:25fc:8df1::/64 && dst-len == 128) { accept }"
/snmp
set enabled=yes
/system clock
set time-zone-autodetect=no time-zone-name=America/New_York
/system identity
set name=router
/system logging
add action=loki topics=info
add action=loki topics=warning
add action=loki topics=error
add action=loki topics=critical
/system ntp client
set enabled=yes
/system ntp server
set enabled=yes
/system ntp client servers
add address=216.239.35.12
add address=162.159.200.1
/tool bandwidth-server
set enabled=no
/tool graphing interface
add allow-address=192.168.5.0/24 interface=2GWAN store-on-disk=no
add allow-address=192.168.5.0/24 interface=10GsfpLAN store-on-disk=no
add allow-address=192.168.5.0/24 interface=ether3 store-on-disk=no
add allow-address=192.168.5.0/24 interface=jetkvm store-on-disk=no
add allow-address=192.168.5.0/24 interface=ether6 store-on-disk=no
add allow-address=192.168.5.0/24 interface=cam-front store-on-disk=no
add allow-address=192.168.5.0/24 interface=core-poe store-on-disk=no
add allow-address=192.168.5.0/24 interface=pite store-on-disk=no
add allow-address=192.168.5.0/24 interface=u7-lite store-on-disk=no
/tool graphing resource
add allow-address=192.168.5.0/24 store-on-disk=no
/tool mac-server
set allowed-interface-list=LAN
/tool mac-server mac-winbox
set allowed-interface-list=LAN
/tool netwatch
add comment="ingress-follow: runs the follower every minute (test-script; devi\
    ce-mode home blocks scheduler); see argo docs/2026-10-15-fungible-ingress.\
    md" host=john2143.com interval=1m name=ingress-follow test-script=\
    "/system script run ingress-follow" timeout=3s type=dns
add comment="lan-hairpin: keeps address-list wan-public and the LAN mirrors cu\
    rrent; see argo docs/network-edge.md" host=john2143.com interval=1m name=\
    lan-hairpin test-script="/system script run lan-hairpin" timeout=3s type=\
    dns
add comment="reolink-ip-refresh: rebuilds address-list reolink-update every 15\
    m (test-script; device-mode home blocks scheduler); see dotfiles network-c\
    onfigs/scripts/reolink-ip-refresh.rsc" host=reolink.com interval=15m \
    name=reolink-ip-refresh test-script=\
    "/system script run reolink-ip-refresh" timeout=3s type=dns
add comment="v6-routed-prefix-guard: deprecates the routed LAN /64 if the WAN \
    /56 changes; see dotfiles network-configs/scripts/v6-routed-prefix-guard.r\
    sc" host=john2143.com interval=1m name=v6-routed-prefix-guard \
    test-script="/system script run v6-routed-prefix-guard" timeout=3s type=\
    dns
/tool sniffer
set filter-ip-address=108.56.153.222/32
