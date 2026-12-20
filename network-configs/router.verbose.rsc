# 2026-12-19 19:06:11 by RouterOS 7.24.5
# software id = 7RHC-3MMG
#
# model = RB5009UPr+S+
# serial number = HKG0AWJZPCK
/interface ethernet
set [ find default-name=ether1 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full,2.5G-baseT" arp=\
    enabled arp-timeout=auto auto-negotiation=yes bandwidth=\
    unlimited/unlimited comment="WAN: Verizon CR1000B 192.168.0.1" disabled=\
    no l2mtu=1514 loop-protect=default loop-protect-disable-time=5m \
    loop-protect-send-interval=5s mac-address=04:F4:1C:E3:71:27 mtu=1500 \
    name=2GWAN orig-mac-address=04:F4:1C:E3:71:27 poe-out=auto-on \
    poe-priority=10 power-cycle-interval=none !power-cycle-ping-address \
    power-cycle-ping-enabled=no !power-cycle-ping-timeout rx-flow-control=off \
    tx-flow-control=off
set [ find default-name=sfp-sfpplus1 ] advertise="10M-baseT-half,10M-baseT-ful\
    l,100M-baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full,1G-baseX,2.5\
    G-baseT,2.5G-baseX,5G-baseT,10G-baseT,10G-baseSR-LR,10G-baseCR" arp=\
    enabled arp-timeout=auto auto-negotiation=yes bandwidth=\
    unlimited/unlimited comment="10G uplink to core sfp-sfpplus4" disabled=no \
    l2mtu=1514 loop-protect=default loop-protect-disable-time=5m \
    loop-protect-send-interval=5s mac-address=04:F4:1C:E3:71:2F mtu=1500 \
    name=10GsfpLAN orig-mac-address=04:F4:1C:E3:71:2F rx-flow-control=off \
    sfp-ignore-rx-los=no sfp-rate-select=high sfp-shutdown-temperature=95C \
    tx-flow-control=off
set [ find default-name=ether7 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full" arp=enabled \
    arp-timeout=auto auto-negotiation=yes bandwidth=unlimited/unlimited \
    comment="Front driveway camera 192.168.1.66, own power" disabled=no \
    l2mtu=1514 loop-protect=default loop-protect-disable-time=5m \
    loop-protect-send-interval=5s mac-address=04:F4:1C:E3:71:2D mtu=1500 \
    name=cam-front orig-mac-address=04:F4:1C:E3:71:2D poe-out=auto-on \
    poe-priority=10 power-cycle-interval=none !power-cycle-ping-address \
    power-cycle-ping-enabled=no !power-cycle-ping-timeout rx-flow-control=off \
    tx-flow-control=off
set [ find default-name=ether2 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full" arp=enabled \
    arp-timeout=auto auto-negotiation=yes bandwidth=unlimited/unlimited \
    comment="core switch ether1: PoE power + 1G mgmt. NEVER poe-out=off" \
    disabled=no l2mtu=1514 loop-protect=default loop-protect-disable-time=5m \
    loop-protect-send-interval=5s mac-address=04:F4:1C:E3:71:28 mtu=1500 \
    name=core-poe orig-mac-address=04:F4:1C:E3:71:28 poe-out=auto-on \
    poe-priority=10 power-cycle-interval=none !power-cycle-ping-address \
    power-cycle-ping-enabled=no !power-cycle-ping-timeout rx-flow-control=off \
    tx-flow-control=off
set [ find default-name=ether3 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full" arp=enabled \
    arp-timeout=auto auto-negotiation=yes bandwidth=unlimited/unlimited \
    comment="unconfirmed peer: link up, no MAC learned; flaps coincide with na\
    s reboots" disabled=no l2mtu=1514 loop-protect=default \
    loop-protect-disable-time=5m loop-protect-send-interval=5s mac-address=\
    04:F4:1C:E3:71:29 mtu=1500 name=ether3 orig-mac-address=04:F4:1C:E3:71:29 \
    poe-out=auto-on poe-priority=10 power-cycle-interval=none \
    !power-cycle-ping-address power-cycle-ping-enabled=no \
    !power-cycle-ping-timeout rx-flow-control=off tx-flow-control=off
set [ find default-name=ether6 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full" arp=enabled \
    arp-timeout=auto auto-negotiation=yes bandwidth=unlimited/unlimited \
    comment=empty disabled=no l2mtu=1514 loop-protect=default \
    loop-protect-disable-time=5m loop-protect-send-interval=5s mac-address=\
    04:F4:1C:E3:71:2C mtu=1500 name=ether6 orig-mac-address=04:F4:1C:E3:71:2C \
    poe-out=auto-on poe-priority=10 power-cycle-interval=none \
    !power-cycle-ping-address power-cycle-ping-enabled=no \
    !power-cycle-ping-timeout rx-flow-control=off tx-flow-control=off
set [ find default-name=ether4 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full" arp=enabled \
    arp-timeout=auto auto-negotiation=yes bandwidth=unlimited/unlimited \
    comment="JetKVM 192.168.5.187 (100M link is normal)" disabled=no l2mtu=\
    1514 loop-protect=default loop-protect-disable-time=5m \
    loop-protect-send-interval=5s mac-address=04:F4:1C:E3:71:2A mtu=1500 \
    name=jetkvm orig-mac-address=04:F4:1C:E3:71:2A poe-out=auto-on \
    poe-priority=10 power-cycle-interval=none !power-cycle-ping-address \
    power-cycle-ping-enabled=no !power-cycle-ping-timeout rx-flow-control=off \
    tx-flow-control=off
set [ find default-name=ether8 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full" arp=enabled \
    arp-timeout=auto auto-negotiation=yes bandwidth=unlimited/unlimited \
    comment="pite (Raspberry Pi k3s agent) 192.168.5.9" disabled=no l2mtu=\
    1514 loop-protect=default loop-protect-disable-time=5m \
    loop-protect-send-interval=5s mac-address=04:F4:1C:E3:71:2E mtu=1500 \
    name=pite orig-mac-address=04:F4:1C:E3:71:2E poe-out=auto-on \
    poe-priority=10 power-cycle-interval=none !power-cycle-ping-address \
    power-cycle-ping-enabled=no !power-cycle-ping-timeout rx-flow-control=off \
    tx-flow-control=off
set [ find default-name=ether5 ] advertise="10M-baseT-half,10M-baseT-full,100M\
    -baseT-half,100M-baseT-full,1G-baseT-half,1G-baseT-full" arp=enabled \
    arp-timeout=auto auto-negotiation=yes bandwidth=unlimited/unlimited \
    comment="U7 Lite AP, PoE. U7 Mesh uplinks wirelessly to it" disabled=no \
    l2mtu=1514 loop-protect=default loop-protect-disable-time=5m \
    loop-protect-send-interval=5s mac-address=04:F4:1C:E3:71:2B mtu=1500 \
    name=u7-lite orig-mac-address=04:F4:1C:E3:71:2B poe-out=auto-on \
    poe-priority=10 power-cycle-interval=none !power-cycle-ping-address \
    power-cycle-ping-enabled=no !power-cycle-ping-timeout rx-flow-control=off \
    tx-flow-control=off
/interface wireguard
add comment="wg-platform: platform cluster" disabled=no listen-port=51822 \
    mtu=1420 name=wg-platform
add comment="WireGuard remote access" disabled=no listen-port=51820 mtu=1420 \
    name=wg-remote
/queue interface
set wg-platform queue=no-queue
set wg-remote queue=no-queue
/interface ethernet switch
set switch1 cpu-flow-control=yes mirror-egress-target=none name=switch1
/interface ethernet switch port
set "2GWAN" !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set core-poe !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set ether3 !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set jetkvm !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set u7-lite !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set ether6 !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set cam-front !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set pite !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set "10GsfpLAN" !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
set switch1-cpu !egress-rate !ingress-rate mirror-egress=no mirror-ingress=no \
    mirror-ingress-target=none
/interface ethernet switch port-isolation
set "2GWAN" !forwarding-override
set core-poe !forwarding-override
set ether3 !forwarding-override
set jetkvm !forwarding-override
set u7-lite !forwarding-override
set ether6 !forwarding-override
set cam-front !forwarding-override
set pite !forwarding-override
set "10GsfpLAN" !forwarding-override
set switch1-cpu !forwarding-override
/interface list
set [ find name=all ] comment="contains all interfaces" exclude="" include="" \
    name=all
set [ find name=none ] comment="contains no interfaces" exclude="" include="" \
    name=none
set [ find name=dynamic ] comment="contains dynamic interfaces" exclude="" \
    include="" name=dynamic
set [ find name=static ] comment="contains static interfaces" exclude="" \
    include="" name=static
add comment=defconf exclude="" include="" name=WAN
add comment=defconf exclude="" include="" name=LAN
/interface lte apn
set [ find default=yes ] add-default-route=yes apn=internet authentication=\
    none default-route-distance=2 ip-type=auto name=default use-network-apn=\
    yes use-peer-dns=yes
/interface macsec profile
set [ find default-name=default ] ciphers=aes-gcm-128 name=default \
    server-priority=10
/ip dhcp-client option
set clientid_duid code=61 name=clientid_duid value="0xff\$(CLIENT_DUID)"
set clientid code=61 name=clientid value="0x01\$(CLIENT_MAC)"
set hostname code=12 name=hostname value="\$(HOSTNAME)"
/ip hotspot profile
set [ find default=yes ] dns-name="" hotspot-address=0.0.0.0 html-directory=\
    hotspot html-directory-override="" http-cookie-lifetime=3d http-proxy=\
    0.0.0.0:0 install-hotspot-queue=no login-by=cookie,http-chap name=default \
    smtp-server=0.0.0.0 split-user-domain=no use-radius=no
/ip hotspot user profile
set [ find default=yes ] add-mac-cookie=yes address-list="" idle-timeout=none \
    !insert-queue-before keepalive-timeout=2m mac-cookie-timeout=3d name=\
    default !parent-queue !queue-type shared-users=1 status-autorefresh=1m \
    transparent-proxy=no
/ip ipsec mode-config
set [ find default=yes ] name=request-only responder=no use-responder-dns=\
    exclusively
/ip ipsec policy group
set [ find default=yes ] name=default
/ip ipsec profile
set [ find default=yes ] dh-group=modp2048,modp1024 dpd-interval=8s \
    dpd-maximum-failures=4 enc-algorithm=aes-128,3des hash-algorithm=sha1 \
    lifetime=1d name=default nat-traversal=yes ppk=no proposal-check=obey
/ip ipsec proposal
set [ find default=yes ] auth-algorithms=sha1 disabled=no enc-algorithms=\
    aes-256-cbc,aes-192-cbc,aes-128-cbc lifetime=30m name=default pfs-group=\
    modp1024
/ip pool
add name=dhcp ranges=192.168.5.50-192.168.5.254
/ip smb users
set [ find default=yes ] disabled=no name=guest read-only=yes
/ipv6 dhcp-relay option
set client_mac code=79 name=client_mac only-if-mac-available=yes value=\
    "0x0001\$(CLIENT_MAC)"
/ipv6 dhcp-server option
add code=23 comment="lan-dns: DHCPv6 DNS = router ULA, not Verizon" name=\
    dns-router-ula value=0xfd000001000000000000000000000001
/ipv6 pool
add name=ula-addr-pool prefix=fd00:1::/64 prefix-length=128
/ppp profile
set *0 address-list="" !bridge !bridge-horizon bridge-learning=default \
    !bridge-path-cost !bridge-port-priority !bridge-port-trusted \
    !bridge-port-vid change-tcp-mss=yes !dhcpv6-lease-time !dhcpv6-use-radius \
    !dns-server !idle-timeout !incoming-filter !insert-queue-before \
    !interface-list !local-address name=default on-down="" on-up="" only-one=\
    default !outgoing-filter !parent-queue !queue-type !rate-limit \
    !remote-address !remote-ipv6-prefix-reuse !session-timeout \
    use-compression=default use-encryption=default use-ipv6=yes use-mpls=\
    default use-upnp=default !wins-server
set *FFFFFFFE address-list="" !bridge !bridge-horizon bridge-learning=default \
    !bridge-path-cost !bridge-port-priority !bridge-port-trusted \
    !bridge-port-vid change-tcp-mss=yes !dhcpv6-lease-time !dhcpv6-use-radius \
    !dns-server !idle-timeout !incoming-filter !insert-queue-before \
    !interface-list !local-address name=default-encryption on-down="" on-up=\
    "" only-one=default !outgoing-filter !parent-queue !queue-type \
    !rate-limit !remote-address !remote-ipv6-prefix-reuse !session-timeout \
    use-compression=default use-encryption=yes use-ipv6=yes use-mpls=default \
    use-upnp=default !wins-server
/queue type
set 0 kind=pfifo name=default pfifo-limit=50
set 1 kind=pfifo name=ethernet-default pfifo-limit=50
set 2 kind=sfq name=wireless-default sfq-allot=1514 sfq-perturb=5
set 3 kind=red name=synchronous-default red-avg-packet=1000 red-burst=20 \
    red-limit=60 red-max-threshold=50 red-min-threshold=10
set 4 kind=sfq name=hotspot-default sfq-allot=1514 sfq-perturb=5
set 5 kind=pcq name=pcq-upload-default pcq-burst-rate=0 pcq-burst-threshold=0 \
    pcq-burst-time=10s pcq-classifier=src-address pcq-dst-address-mask=32 \
    pcq-dst-address6-mask=128 pcq-limit=50KiB pcq-rate=0 \
    pcq-src-address-mask=32 pcq-src-address6-mask=128 pcq-total-limit=2000KiB
set 6 kind=pcq name=pcq-download-default pcq-burst-rate=0 \
    pcq-burst-threshold=0 pcq-burst-time=10s pcq-classifier=dst-address \
    pcq-dst-address-mask=32 pcq-dst-address6-mask=128 pcq-limit=50KiB \
    pcq-rate=0 pcq-src-address-mask=32 pcq-src-address6-mask=128 \
    pcq-total-limit=2000KiB
set 7 kind=none name=only-hardware-queue
set 8 kind=mq-pfifo mq-pfifo-limit=50 name=multi-queue-ethernet-default
set 9 kind=pfifo name=default-small pfifo-limit=10
/queue interface
set "2GWAN" queue=only-hardware-queue
set "10GsfpLAN" queue=only-hardware-queue
set cam-front queue=only-hardware-queue
set core-poe queue=only-hardware-queue
set ether3 queue=only-hardware-queue
set ether6 queue=only-hardware-queue
set jetkvm queue=only-hardware-queue
set pite queue=only-hardware-queue
set u7-lite queue=only-hardware-queue
/routing bgp instance
add as=65001 name=bgp-instance-1 router-id=192.168.5.1 vrf=main
/routing bgp template
set default afi=ip,ipv6 as=65001 name=default
/snmp community
set [ find default=yes ] addresses=127.0.0.1/32 authentication-protocol=MD5 \
    disabled=no encryption-protocol=DES name=public read-access=no security=\
    none write-access=no
add addresses=192.168.5.9/32,192.168.5.209/32 authentication-protocol=SHA1 \
    disabled=no encryption-protocol=AES name=pite read-access=yes security=\
    private write-access=no
/system logging action
set 0 memory-lines=1000 memory-stop-on-full=no name=memory target=memory
set 1 disk-file-count=2 disk-file-name=log disk-lines-per-file=1000 \
    disk-stop-on-full=no name=disk target=disk
set 2 name=echo remember=yes target=echo
set 3 name=remote remote=0.0.0.0 remote-log-format=default remote-port=514 \
    remote-protocol=udp src-address=0.0.0.0 target=remote vrf=main
add add-topics-string=no name=loki remote=192.168.6.25 remote-log-format=\
    syslog remote-port=514 remote-protocol=udp src-address=192.168.5.1 \
    syslog-facility=local0 syslog-severity=auto syslog-time-format=bsd-syslog \
    target=remote vrf=main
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
/user group
set read name=read policy="local,telnet,ssh,reboot,read,test,winbox,password,w\
    eb,sniff,sensitive,api,romon,rest-api,!ftp,!write,!policy" skin=default
set write name=write policy="local,telnet,ssh,reboot,read,write,test,winbox,pa\
    ssword,web,sniff,sensitive,api,romon,rest-api,!ftp,!policy" skin=default
set full name=full policy="local,telnet,ssh,ftp,reboot,read,write,policy,test,\
    winbox,password,web,sniff,sensitive,api,romon,rest-api" skin=default
/certificate settings
set builtin-trust-store=default crl-download=no crl-store=ram crl-use=no
/console settings
set log-script-errors=yes sanitize-names=no tab-width=4
/disk settings
set auto-media-interface=bridge auto-media-sharing=yes auto-smb-sharing=yes \
    auto-smb-user=guest default-mount-point-template="[slot]"
/ip smb
set comment=MikrotikSMB domain=MSHOME enabled=auto interfaces=all
/interface bridge
add admin-mac=04:F4:1C:E3:71:28 ageing-time=5m arp=enabled arp-timeout=auto \
    auto-mac=no comment=defconf !dhcp-agent-circuit-id !dhcp-agent-remote-id \
    dhcp-snooping=no !dhcpv6-agent-circuit-id !dhcpv6-agent-remote-id \
    dhcpv6-snooping=no disabled=no fast-forward=yes forward-delay=15s \
    igmp-snooping=no max-learned-entries=auto max-message-age=20s \
    mlag-heartbeat=5s mlag-peer-port=none mlag-priority=128 mtu=auto name=\
    bridge port-cost-mode=long priority=0x8000 protocol-mode=rstp ra-guard=no \
    transmit-hold-count=6 vlan-filtering=no
/queue interface
set bridge queue=no-queue
/interface bridge port
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=core-poe \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=ether3 \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=jetkvm \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=u7-lite \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=ether6 \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=cam-front \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=pite \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
add auto-isolate=no bpdu-guard=no bridge=bridge broadcast-flood=yes comment=\
    defconf disabled=no edge=auto fast-leave=no frame-types=admit-all \
    horizon=none hw=yes ingress-filtering=yes interface=10GsfpLAN \
    !internal-path-cost learn=auto multicast-router=temporary-query \
    mvrp-applicant-state=normal-participant mvrp-registrar-state=normal \
    !path-cost point-to-point=auto priority=0x80 pvid=1 restricted-role=no \
    restricted-tcn=no tag-stacking=no trusted=no trusted-dhcpv6=no \
    trusted-ra=no unknown-multicast-flood=yes unknown-unicast-flood=yes
/interface bridge settings
set allow-fast-path=yes use-ip-firewall=no use-ip-firewall-for-pppoe=no \
    use-ip-firewall-for-vlan=no
/ip firewall connection tracking
set enabled=auto generic-timeout=10m icmp-timeout=10s liberal-tcp-tracking=no \
    loose-tcp-tracking=yes tcp-close-timeout=10s tcp-close-wait-timeout=10s \
    tcp-established-timeout=1d tcp-fin-wait-timeout=10s tcp-last-ack-timeout=\
    10s tcp-max-retrans-timeout=5m tcp-syn-received-timeout=5s \
    tcp-syn-sent-timeout=5s tcp-time-wait-timeout=10s tcp-unacked-timeout=5m \
    udp-stream-timeout=3m udp-timeout=30s
/ip neighbor discovery-settings
set add-dns-entries=no add-dns-entries-suffix=lan discover-interface-list=LAN \
    discover-interval=30s dying-gasp=no lldp-mac-phy-config=no \
    lldp-max-frame-size=no lldp-med=yes lldp-med-net-policy-vlan=disabled \
    lldp-poe-in-power=yes lldp-poe-power=yes lldp-vlan-info=no mode=tx-and-rx \
    protocol=cdp,lldp,mndp
/ip settings
set accept-redirects=no accept-source-route=no allow-fast-path=yes \
    arp-timeout=30s icmp-errors-use-inbound-interface-address=no \
    icmp-rate-limit=10 icmp-rate-mask=0x1818 ip-forward=yes \
    ipv4-fragment-time=3 ipv4-high-fragment-thresh=16.0MiB \
    ipv4-multipath-hash-policy=l3 max-neighbor-entries=16384 rp-filter=no \
    secure-redirects=yes send-redirects=yes tcp-syncookies=no tcp-timestamps=\
    random-offset
/ipv6 settings
set accept-redirects=yes-if-forwarding-disabled accept-router-advertisements=\
    yes accept-router-advertisements-on=all allow-fast-path=yes disable-ipv6=\
    no disable-link-local-address=no forward=yes max-neighbor-entries=16384 \
    min-neighbor-entries=4096 multipath-hash-policy=l3 \
    soft-max-neighbor-entries=8192 stale-neighbor-detect-interval=30 \
    stale-neighbor-timeout=60
/interface detect-internet
set detect-interface-list=none internet-interface-list=none \
    lan-interface-list=none request-interval=2m wan-interface-list=none
/interface ethernet poe settings
set psu1-max-power="96W (jack)" psu2-max-power="150W (2pin)"
/interface l2tp-server server
set accept-proto-version=all accept-pseudowire-type=all allow-fast-path=no \
    authentication=pap,chap,mschap1,mschap2 caller-id-type=ip-address \
    default-profile=default-encryption enabled=no keepalive-timeout=30 \
    l2tpv3-circuit-id="" l2tpv3-cookie-length=0 l2tpv3-digest-hash=md5 \
    !l2tpv3-ether-interface-list max-mru=1450 max-mtu=1450 max-sessions=\
    unlimited mrru=disabled one-session-per-host=no use-ipsec=no
/interface list member
add comment=defconf disabled=no interface=bridge list=LAN
add disabled=no interface=2GWAN list=WAN
/interface lte settings
set esim-channel=auto firmware-path=firmware link-recovery-timer=120 mode=\
    auto
/interface pptp-server server
# PPTP connections are considered unsafe, it is suggested to use a more modern VPN protocol instead
set authentication=mschap1,mschap2 default-profile=default-encryption \
    enabled=no keepalive-timeout=30 max-mru=1450 max-mtu=1450 mrru=disabled
/interface sstp-server server
set authentication=pap,chap,mschap1,mschap2 certificate=none ciphers=\
    aes256-sha,aes256-gcm-sha384 default-profile=default enabled=no \
    keepalive-timeout=60 max-mru=1500 max-mtu=1500 mrru=disabled pfs=no port=\
    443 tls-version=any verify-client-certificate=no
/interface wifi cap
set enabled=no
/interface wifi capsman
set enabled=no
/interface wireguard peers
add allowed-address=10.99.0.2/32,10.244.0.0/16 client-allowed-address="" \
    client-endpoint="" comment="2143-k8s cluster: postgres client + tunnel" \
    disabled=no endpoint-address="" endpoint-port=0 interface=wg-remote name=\
    peer1 public-key="jUMIaOQP8hPqzw3t//WZrpt/WTFkRzkD18LBM27RlEE="
add allowed-address=10.97.0.11/32 client-allowed-address="" client-endpoint=\
    "" comment="platform: plat-bos (wg-home)" disabled=no endpoint-address="" \
    endpoint-port=0 interface=wg-platform name=peer2 public-key=\
    "Pcx5CYlnS0X/n6yWIS439btizpxd1KSxmK20JnTYm0A="
add allowed-address=10.97.0.12/32 client-allowed-address="" client-endpoint=\
    "" comment="platform: plat-nyc (wg-home)" disabled=no endpoint-address="" \
    endpoint-port=0 interface=wg-platform name=peer3 public-key=\
    "OetGVz0+8HGhUnzEu+U9/ZbVlXvRikBaLLgsmptCbmU="
/ip address
add address=192.168.0.2/24 disabled=no interface=2GWAN network=192.168.0.0
add address=192.168.1.1/24 disabled=no interface=bridge network=192.168.1.0
add address=192.168.88.254/24 disabled=no interface=bridge network=\
    192.168.88.0
add address=10.99.0.1/24 comment="wg-remote tunnel subnet" disabled=no \
    interface=wg-remote network=10.99.0.0
add address=192.168.5.1/24 comment=defconf disabled=no interface=bridge \
    network=192.168.5.0
add address=192.168.5.49/32 comment=\
    "LAN hairpin SNAT source; see argo docs/network-edge.md" disabled=no \
    interface=bridge network=192.168.5.49
add address=10.98.0.1/24 comment="wg-platform: 10.98.0.1/24" disabled=no \
    interface=wg-platform network=10.98.0.0
/ip arp
add address=192.168.5.36 disabled=no interface=bridge mac-address=\
    0C:C4:7A:BD:63:3D published=no
/ip cloud
set back-to-home-vpn=revoked-and-disabled ddns-enabled=auto \
    ddns-update-interval=none update-time=yes
/ip cloud advanced
set use-local-address=no
/ip dhcp-client
add add-default-route=yes allow-reconfigure=no check-gateway=none comment=\
    defconf default-route-distance=1 default-route-tables=default \
    dhcp-options=hostname,clientid disabled=no interface=2GWAN name=2GWAN \
    use-broadcast=both use-peer-dns=yes use-peer-ntp=yes
/ip dhcp-server
add add-dns-entries-suffix=lan address-lists="" address-pool=dhcp disabled=no \
    dynamic-lease-identifiers=client-mac,client-id interface=bridge \
    lease-script="" lease-time=30m name=dchp1 support-broadband-tr101=no \
    use-radius=no use-reconfigure=no
/ip dhcp-server config
set accounting=yes interim-update=0s radius-password=empty store-leases-disk=\
    5m
/ip dhcp-server lease
add address=192.168.1.66 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue client-id=1:ec:71:db:3e:2f:21 \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    EC:71:DB:3E:2F:21 !parent-queue !queue-type server=dchp1
add address=192.168.5.170 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue client-id=1:94:a9:90:6c:70:88 \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    94:A9:90:6C:70:88 !parent-queue !queue-type server=dchp1
add address=192.168.1.65 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue client-id=1:94:b3:f7:18:52:cc \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    94:B3:F7:18:52:CC !parent-queue !queue-type server=dchp1
add address=192.168.5.165 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue client-id=1:80:f1:b2:52:f0:c8 \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    80:F1:B2:52:F0:C8 !parent-queue !queue-type server=dchp1
add address=192.168.5.175 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue client-id=1:e8:4d:d0:c1:54:20 \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    E8:4D:D0:C1:54:20 !parent-queue !queue-type server=dchp1
add address=192.168.1.67 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment="Reolink NVR" \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    EC:71:DB:8B:92:93 !parent-queue !queue-type server=dchp1
add address=192.168.1.60 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment="Back yard" \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    78:93:C3:8E:34:9F !parent-queue !queue-type server=dchp1
add address=192.168.1.61 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment=Garage dhcp-option="" \
    disabled=no !insert-queue-before mac-address=EC:71:DB:F4:DC:49 \
    !parent-queue !queue-type server=dchp1
add address=192.168.1.63 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment="Front porch" \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    EC:71:DB:89:D8:8B !parent-queue !queue-type server=dchp1
add address=192.168.1.64 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment="Front Gate" \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    EC:71:DB:65:58:A3 !parent-queue !queue-type server=dchp1
add address=192.168.5.127 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue dhcp-option="" disabled=no \
    !insert-queue-before mac-address=C8:FF:77:57:E0:3D !parent-queue \
    !queue-type server=dchp1
add address=192.168.5.36 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment="closet 10GbE NIC" \
    dhcp-option="" disabled=no !insert-queue-before mac-address=\
    0C:C4:7A:BD:63:3D !parent-queue !queue-type server=dchp1
add address=192.168.5.76 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment=arch dhcp-option="" \
    disabled=no !insert-queue-before mac-address=98:B7:85:23:48:90 \
    !parent-queue !queue-type
add address=192.168.5.9 address-lists="" agent-circuit-id="" agent-remote-id=\
    "" !allow-dual-stack-queue client-id=1:dc:a6:32:25:51:6e dhcp-option="" \
    disabled=no !insert-queue-before mac-address=DC:A6:32:25:51:6E \
    !parent-queue !queue-type server=dchp1
add address=192.168.5.209 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue client-id=1:c4:3d:1a:f3:e:76 \
    comment="office k3s node (static)" dhcp-option="" disabled=no \
    !insert-queue-before mac-address=C4:3D:1A:F3:0E:76 !parent-queue \
    !queue-type server=dchp1
add address=192.168.5.68 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue client-id=1:bc:24:11:19:22:f9 \
    comment="big k3s node (static)" dhcp-option="" disabled=no \
    !insert-queue-before mac-address=BC:24:11:19:22:F9 !parent-queue \
    !queue-type server=dchp1
add address=192.168.5.40 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment=np1 dhcp-option="" \
    disabled=no !insert-queue-before mac-address=BC:24:11:00:00:40 \
    !parent-queue !queue-type server=dchp1
add address=192.168.5.41 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment=np2 dhcp-option="" \
    disabled=no !insert-queue-before mac-address=BC:24:11:00:00:41 \
    !parent-queue !queue-type server=dchp1
add address=192.168.5.42 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment=np3 dhcp-option="" \
    disabled=no !insert-queue-before mac-address=BC:24:11:00:00:42 \
    !parent-queue !queue-type server=dchp1
add address=192.168.5.50 address-lists="" agent-circuit-id="" \
    agent-remote-id="" !allow-dual-stack-queue comment=plat-home dhcp-option=\
    "" disabled=no !insert-queue-before mac-address=BC:24:11:00:00:50 \
    !parent-queue !queue-type server=dchp1
/ip dhcp-server network
add address=192.168.1.0/24 caps-manager="" dhcp-option="" dns-server=\
    192.168.5.1 gateway=192.168.1.1 !next-server ntp-server="" wins-server=""
add address=192.168.5.0/24 caps-manager="" dhcp-option="" dns-server=\
    192.168.5.1 gateway=192.168.5.1 netmask=24 !next-server ntp-server="" \
    wins-server=""
/ip dns
set address-list-extra-time=0s allow-remote-requests=yes cache-max-ttl=1w \
    cache-size=2048KiB doh-max-concurrent-queries=50 \
    doh-max-server-connections=5 doh-timeout=5s max-concurrent-queries=100 \
    max-concurrent-tcp-sessions=20 max-udp-packet-size=4096 \
    mdns-repeat-ifaces="" query-server-timeout=2s query-total-timeout=10s \
    servers=1.1.1.1,1.0.0.1 use-doh-server="" verify-doh-cert=no vrf=main
/ip dns static
add address=192.168.5.1 comment=defconf disabled=no name=router.lan ttl=1d \
    type=A
/ip firewall address-list
add address=192.168.5.36 comment=closet disabled=no dynamic=no list=k8s-nodes
add address=192.168.5.76 comment=arch disabled=no dynamic=no list=k8s-nodes
add address=192.168.5.175 comment=nas disabled=no dynamic=no list=k8s-nodes
add address=192.168.5.68 comment=big disabled=no dynamic=no list=k8s-nodes
add address=192.168.5.9 comment=pite disabled=no dynamic=no list=k8s-nodes
add address=192.168.5.209 comment=office disabled=no dynamic=no list=\
    k8s-nodes
add address=192.168.5.40 comment=np1 disabled=no dynamic=no list=k8s-nodes
add address=192.168.5.41 comment=np2 disabled=no dynamic=no list=k8s-nodes
add address=192.168.5.42 comment=np3 disabled=no dynamic=no list=k8s-nodes
add address=108.56.153.222 comment="WAN IPv4, kept by script lan-hairpin" \
    disabled=no dynamic=no list=wan-public
add address=107.20.245.223 comment=reolink.com disabled=no dynamic=no list=\
    reolink-update
add address=34.194.118.148 comment=reolink.com disabled=no dynamic=no list=\
    reolink-update
add address=104.18.25.250 comment=apis.reolink.com disabled=no dynamic=no \
    list=reolink-update
add address=104.18.24.250 comment=apis.reolink.com disabled=no dynamic=no \
    list=reolink-update
add address=104.18.31.228 comment=home-cdn.reolink.us disabled=no dynamic=no \
    list=reolink-update
add address=104.18.30.228 comment=home-cdn.reolink.us disabled=no dynamic=no \
    list=reolink-update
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
    in-interface-list=LAN new-connection-mark=lan-hairpin passthrough=yes
/ip firewall nat
add action=dst-nat chain=dstnat comment="teamspeak voice (udp/9987) -> .6.15" \
    !connection-bytes !connection-limit !connection-mark !connection-rate \
    !connection-type !content disabled=no !dscp !dst-address \
    !dst-address-list !dst-address-type !dst-limit dst-port=9987 !fragment \
    !icmp-options !in-bridge-port !in-bridge-port-list !in-interface \
    in-interface-list=WAN !ingress-priority !ipsec-policy !ipv4-options \
    !layer7-protocol !limit log=no log-prefix="" !nth !out-bridge-port \
    !out-bridge-port-list !out-interface !out-interface-list !packet-mark \
    !packet-size !per-connection-classifier !port !priority protocol=udp !psd \
    !random !routing-mark !src-address !src-address-list !src-address-type \
    !src-mac-address !src-port !tcp-mss !time to-addresses=192.168.6.15 \
    to-ports=9987 !ttl
add action=dst-nat chain=dstnat comment=\
    "teamspeak file transfer (tcp/30033) -> .6.15" !connection-bytes \
    !connection-limit !connection-mark !connection-rate !connection-type \
    !content disabled=no !dscp !dst-address !dst-address-list \
    !dst-address-type !dst-limit dst-port=30033 !fragment !icmp-options \
    !in-bridge-port !in-bridge-port-list !in-interface in-interface-list=WAN \
    !ingress-priority !ipsec-policy !ipv4-options !layer7-protocol !limit \
    log=no log-prefix="" !nth !out-bridge-port !out-bridge-port-list \
    !out-interface !out-interface-list !packet-mark !packet-size \
    !per-connection-classifier !port !priority protocol=tcp !psd !random \
    !routing-mark !src-address !src-address-list !src-address-type \
    !src-mac-address !src-port !tcp-mss !time to-addresses=192.168.6.15 \
    to-ports=30033 !ttl
add action=dst-nat chain=dstnat comment=\
    "ingress http (tcp/80) -> traefik VIP (ingress-follow)" !connection-bytes \
    !connection-limit !connection-mark !connection-rate !connection-type \
    !content disabled=no !dscp !dst-address !dst-address-list \
    !dst-address-type !dst-limit dst-port=80 !fragment !icmp-options \
    !in-bridge-port !in-bridge-port-list !in-interface in-interface-list=WAN \
    !ingress-priority !ipsec-policy !ipv4-options !layer7-protocol !limit \
    log=no log-prefix="" !nth !out-bridge-port !out-bridge-port-list \
    !out-interface !out-interface-list !packet-mark !packet-size \
    !per-connection-classifier !port !priority protocol=tcp !psd !random \
    !routing-mark !src-address !src-address-list !src-address-type \
    !src-mac-address !src-port !tcp-mss !time to-addresses=192.168.6.6 \
    to-ports=80 !ttl
add action=dst-nat chain=dstnat comment=\
    "ingress https (tcp/443) -> traefik VIP (ingress-follow)" \
    !connection-bytes !connection-limit !connection-mark !connection-rate \
    !connection-type !content disabled=no !dscp !dst-address \
    !dst-address-list !dst-address-type !dst-limit dst-port=443 !fragment \
    !icmp-options !in-bridge-port !in-bridge-port-list !in-interface \
    in-interface-list=WAN !ingress-priority !ipsec-policy !ipv4-options \
    !layer7-protocol !limit log=no log-prefix="" !nth !out-bridge-port \
    !out-bridge-port-list !out-interface !out-interface-list !packet-mark \
    !packet-size !per-connection-classifier !port !priority protocol=tcp !psd \
    !random !routing-mark !src-address !src-address-list !src-address-type \
    !src-mac-address !src-port !tcp-mss !time to-addresses=192.168.6.6 \
    to-ports=443 !ttl
add action=masquerade chain=srcnat !connection-bytes !connection-limit \
    !connection-mark !connection-rate !connection-type !content disabled=no \
    !dscp dst-address=!192.168.0.0/24 !dst-address-list !dst-address-type \
    !dst-limit !dst-port !fragment !icmp-options !in-bridge-port \
    !in-bridge-port-list !in-interface !in-interface-list !ingress-priority \
    !ipsec-policy !ipv4-options !layer7-protocol !limit log=no log-prefix="" \
    !nth !out-bridge-port !out-bridge-port-list out-interface=2GWAN \
    !out-interface-list !packet-mark !packet-size !per-connection-classifier \
    !port !priority !protocol !psd !random !routing-mark !src-address \
    !src-address-list !src-address-type !src-mac-address !src-port !tcp-mss \
    !time !to-addresses !to-ports !ttl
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
    in-interface-list=WAN protocol=udp to-addresses=192.168.6.32 !to-ports
add action=dst-nat chain=dstnat comment=\
    "rots previews gameservers (udp/31000-34999) -> .6.33" dst-port=\
    31000-34999 in-interface-list=WAN protocol=udp to-addresses=192.168.6.33 \
    !to-ports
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
    protocol=udp to-addresses=192.168.6.32 !to-ports
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: rots previews gameservers (udp/31000-34999) -> .6.33" \
    dst-address-list=wan-public dst-port=31000-34999 in-interface-list=LAN \
    protocol=udp to-addresses=192.168.6.33 !to-ports
add action=dst-nat chain=dstnat comment=\
    "lan hairpin: terraria (tcp/7777) -> .6.35" dst-address-list=wan-public \
    dst-port=7777 in-interface-list=LAN protocol=tcp to-addresses=\
    192.168.6.35 to-ports=7777
add action=src-nat chain=srcnat comment=\
    "lan hairpin: src-nat hairpin connections" connection-mark=lan-hairpin \
    to-addresses=192.168.5.49 !to-ports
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
    192.168.0.0/16 !to-addresses !to-ports
/ip firewall service-port
set ftp disabled=no ports=21
set tftp disabled=no ports=69
set irc disabled=yes ports=6667
set h323 disabled=no
set sip disabled=no ports=5060,5061 sip-direct-media=yes sip-timeout=1h
set pptp disabled=no
set rtsp disabled=yes ports=554
set udplite disabled=no
set dccp disabled=no
set sctp disabled=no
/ip hotspot service-port
set ftp disabled=no ports=21
/ip hotspot user
set [ find default=yes ] comment="counters and limits for trial users" \
    disabled=no name=default-trial server=all
/ip ipsec policy
set 0 disabled=no dst-address=::/0 group=default proposal=default protocol=\
    all src-address=::/0 template=yes
/ip ipsec settings
set accounting=yes ddos-cookie-threshold=20 interim-update=0s \
    xauth-use-radius=no
/ip media settings
set thumbnails=""
/ip nat-pmp
set enabled=no
/ip proxy
# inactivated, not allowed by device-mode
set always-from-cache=no anonymous=no cache-administrator=webmaster \
    cache-hit-dscp=4 cache-on-disk=no cache-path=web-proxy enabled=no \
    max-cache-object-size=2048KiB max-cache-size=unlimited \
    max-client-connections=600 max-fresh-time=3d max-server-connections=600 \
    parent-proxy=:: parent-proxy-port=0 port=8080 serialize-connections=no \
    src-address=::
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
set ftp available-from="" disabled=yes max-sessions=20 port=21 vrf=main
set ssh available-from="" disabled=no max-sessions=20 port=22 vrf=main
set telnet available-from="" disabled=yes max-sessions=20 port=23 vrf=main
set www-ssl available-from="" certificate=none disabled=yes max-sessions=20 \
    port=443 tls-version=any vrf=main
set reverse-proxy available-from="" certificate=none disabled=yes \
    max-sessions=20 port=443 tls-version=any vrf=main
set www available-from="" disabled=yes max-sessions=20 port=8081 vrf=main
set winbox available-from="" disabled=no max-sessions=20 port=8291 vrf=main
set api available-from="" disabled=yes max-sessions=20 port=8728 vrf=main
set api-ssl available-from="" certificate=none disabled=yes max-sessions=20 \
    port=8729 tls-version=any vrf=main
/ip smb shares
set [ find default=yes ] directory=/pub disabled=yes invalid-users="" name=\
    pub read-only=no require-encryption=no valid-users=""
/ip socks
# inactivated, not allowed by device-mode
set auth-method=none connection-idle-timeout=2m enabled=no max-connections=\
    200 port=1080 version=4 vrf=main
/ip ssh
set ciphers=auto forwarding-enabled=no host-key-size=2048 host-key-type=rsa \
    password-authentication=yes-if-no-key publickey-authentication-options=\
    none strong-crypto=no
/ip tftp settings
set max-block-size=4096
/ip traffic-flow
set active-flow-timeout=30m cache-entries=256k enabled=no \
    inactive-flow-timeout=15s interfaces=all packet-sampling=no \
    sampling-interval=0 sampling-space=0
/ip traffic-flow ipfix
set bytes=yes dst-address=yes dst-address-mask=yes dst-mac-address=yes \
    dst-port=yes first-forwarded=yes gateway=yes icmp-code=yes icmp-type=yes \
    igmp-type=yes in-interface=yes ip-header-length=yes ip-total-length=yes \
    ipv6-flow-label=yes is-multicast=yes last-forwarded=yes nat-dst-address=\
    yes nat-dst-port=yes nat-events=no nat-src-address=yes nat-src-port=yes \
    out-interface=yes packets=yes protocol=yes src-address=yes \
    src-address-mask=yes src-mac-address=yes src-port=yes sys-init-time=yes \
    tcp-ack-num=yes tcp-flags=yes tcp-seq-num=yes tcp-window-size=yes tos=yes \
    ttl=yes udp-length=yes
/ip upnp
set allow-disable-external-interface=no enabled=no show-dummy-rule=yes
/ipv6 address
add address=fd00:1::1/64 advertise=yes auto-link-local=yes disabled=no \
    eui-64=no from-pool="" interface=bridge no-dad=no
add address=2600:4040:25fc:8df0::1/64 advertise=no auto-link-local=yes \
    comment=\
    "routed /60: LAN /64 router address (advertised via static nd prefix)" \
    disabled=no eui-64=no from-pool="" interface=bridge no-dad=no
/ipv6 dhcp-server
add address-lists="" address-pool=static-only dhcp-option=dns-router-ula \
    disabled=no ignore-ia-na-bindings=no interface=bridge lease-time=3d name=\
    ula-dhcp preference=255 prefix-pool=static-only rapid-commit=yes \
    route-distance=1 use-radius=no use-reconfigure=no
/ipv6 dhcp-server binding
add address=fd00:1::36/128 address-lists="" !allow-dual-stack-queue \
    dhcp-option="" disabled=no duid=0x000448750ccae3a454a0f9f03492c0c3c4ed \
    ia-type=na iaid=2138897477 !insert-queue-before life-time=3d \
    !parent-queue prefix-pool=ula-addr-pool !queue-type server=ula-dhcp
/ipv6 firewall address-list
add address=::/128 comment="defconf: unspecified address" disabled=no \
    dynamic=no list=bad_ipv6
add address=::1/128 comment="defconf: lo" disabled=no dynamic=no list=\
    bad_ipv6
add address=fec0::/10 comment="defconf: site-local" disabled=no dynamic=no \
    list=bad_ipv6
add address=::ffff:0.0.0.0/96 comment="defconf: ipv4-mapped" disabled=no \
    dynamic=no list=bad_ipv6
add address=::/96 comment="defconf: ipv4 compat" disabled=no dynamic=no list=\
    bad_ipv6
add address=100::/64 comment="defconf: discard only " disabled=no dynamic=no \
    list=bad_ipv6
add address=2001:db8::/32 comment="defconf: documentation" disabled=no \
    dynamic=no list=bad_ipv6
add address=2001:10::/28 comment="defconf: ORCHID" disabled=no dynamic=no \
    list=bad_ipv6
add address=3ffe::/16 comment="defconf: 6bone" disabled=no dynamic=no list=\
    bad_ipv6
add address=2600:4040:25fc:8df1::/64 comment="Gateway VIPs, public" disabled=\
    no dynamic=no list=cluster-vip6
add address=fd00:6::/64 comment="Gateway VIPs, LAN" disabled=no dynamic=no \
    list=cluster-vip6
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
    connection-state=established,related disabled=no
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
    cluster-vip6 new-mss=1360 passthrough=yes protocol=tcp tcp-flags=syn
add action=change-mss chain=forward comment=\
    "v6: clamp MSS from cluster VIPs (flannel-v6 MTU 1430)" new-mss=1360 \
    passthrough=yes protocol=tcp src-address-list=cluster-vip6 tcp-flags=syn
/ipv6 firewall raw
add action=drop chain=prerouting comment=\
    "anti-spoof: routed /60 never arrives from WAN" in-interface-list=WAN \
    src-address=2600:4040:25fc:8df0::/60
/ipv6 nd
set [ find default=yes ] advertise-dns=no advertise-mac-address=yes disabled=\
    no !dns hop-limit=unspecified interface=all \
    managed-address-configuration=no mtu=unspecified other-configuration=yes \
    !pref64 ra-delay=3s ra-interval=3m20s-10m ra-lifetime=30m ra-preference=\
    medium reachable-time=unspecified retransmit-interval=unspecified
/ipv6 nd prefix
add 6to4-interface=none autonomous=yes comment="routed /60: LAN /64 (preferred\
    -lifetime driven by v6-routed-prefix-guard)" dhcp6-pd-preferred=no \
    disabled=no interface=bridge on-link=yes preferred-lifetime=1h prefix=\
    2600:4040:25fc:8df0::/64 valid-lifetime=2h
/ipv6 nd prefix default
set autonomous=yes dhcp6-pd-preferred=no preferred-lifetime=1w \
    valid-lifetime=4w2d
/ipv6 nd settings
set router-advertisement-ignored-options="" \
    router-advertisement-route-distance=1
/mpls settings
set allow-fast-path=yes dynamic-label-range=16-1048575 propagate-ttl=yes
/ppp aaa
set accounting=yes enable-ipv6-accounting=no interim-update=0s \
    use-circuit-id-in-nas-port-id=no use-radius=no
/radius incoming
set accept=no port=3799 vrf=main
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
/routing igmp-proxy
set query-interval=2m5s query-response-interval=10s quick-leave=no
/routing settings
set check-gateway-ping-count=2 check-gateway-ping-interval=10s \
    check-gateway-ping-timeout=1s policy-rules=\
    mangle,vrf-lookup,vrf-unreach,local,user,main single-process=no
/snmp
set contact="" enabled=yes engine-id-suffix="" location="" src-address=:: \
    trap-community=public trap-generators=temp-exception trap-target="" \
    trap-version=1 vrf=main
/system clock
set time-zone-autodetect=no time-zone-name=America/New_York
/system clock manual
set dst-delta=+00:00 dst-end="1970-01-01 00:00:00" dst-start=\
    "1970-01-01 00:00:00" time-zone=+00:00
/system health settings
set cpu-overtemp-check=no cpu-overtemp-startup-delay=1m \
    cpu-overtemp-threshold=105C
/system identity
set name=router
/system leds
set 0 disabled=no interface=10GsfpLAN leds=sfp-sfpplus1-led type=\
    interface-activity
/system leds settings
set all-leds-off=never
/system logging
set 0 action=memory disabled=no prefix="" regex="" topics=info
set 1 action=memory disabled=no prefix="" regex="" topics=error
set 2 action=memory disabled=no prefix="" regex="" topics=warning
set 3 action=echo disabled=no prefix="" regex="" topics=critical
add action=loki disabled=no prefix="" regex="" topics=info
add action=loki disabled=no prefix="" regex="" topics=warning
add action=loki disabled=no prefix="" regex="" topics=error
add action=loki disabled=no prefix="" regex="" topics=critical
/system note
set note="" show-at-cli-login=no show-at-login=yes
/system ntp client
set enabled=yes mode=unicast servers=216.239.35.12,162.159.200.1 vrf=main
/system ntp server
set auth-key=none broadcast=no broadcast-addresses="" enabled=yes \
    local-clock-stratum=5 manycast=no multicast=no use-local-clock=no vrf=\
    main
/system ntp client servers
add address=216.239.35.12 auth-key=none disabled=no iburst=yes max-poll=10 \
    min-poll=6
add address=162.159.200.1 auth-key=none disabled=no iburst=yes max-poll=10 \
    min-poll=6
/system package local-update mirror
set check-interval=1d enabled=no primary-server=:: secondary-server=:: user=\
    ""
/system package update
set channel=stable check-certificate=yes ip-version=auto mode=https
/system resource hardware usb-settings
set authorization=no
/system resource irq
set 0 cpu=auto
set 1 cpu=auto
set 2 cpu=auto
set 3 cpu=auto
set 4 cpu=auto
set 5 cpu=auto
set 6 cpu=auto
set 7 cpu=auto
set 8 cpu=auto
set 9 cpu=auto
set 10 cpu=auto
set 11 cpu=auto
set 12 cpu=auto
set 13 cpu=auto
set 14 cpu=auto
set 15 cpu=auto
set 16 cpu=auto
set 17 cpu=auto
/system resource irq rps
set "2GWAN" disabled=yes
set core-poe disabled=yes
set ether3 disabled=yes
set jetkvm disabled=yes
set u7-lite disabled=yes
set ether6 disabled=yes
set cam-front disabled=yes
set pite disabled=yes
set "10GsfpLAN" disabled=yes
/system routerboard reset-button
set enabled=no hold-time=0s..1m on-event=""
/system routerboard settings
set auto-upgrade=no boot-device=nand-if-fail-then-ethernet boot-protocol=\
    bootp force-backup-booter=no preboot-etherboot=disabled \
    preboot-etherboot-server=any protected-routerboot=disabled \
    reformat-hold-button=20s reformat-hold-button-max=10m silent-boot=no
/system watchdog
set auto-send-supout=no automatic-supout=yes ping-start-after-boot=5m \
    ping-timeout=1m watch-address=none watchdog-timer=yes
/tool bandwidth-server
set allocate-udp-ports-from=2000 allowed-addresses4="" allowed-addresses6="" \
    authenticate=yes enabled=no max-sessions=100
/tool e-mail
set certificate-verification=no from=<> port=25 server=0.0.0.0 tls=no user="" \
    vrf=main
/tool graphing
set page-refresh=300 store-every=5min
/tool graphing interface
add allow-address=192.168.5.0/24 disabled=no interface=2GWAN store-on-disk=no
add allow-address=192.168.5.0/24 disabled=no interface=10GsfpLAN \
    store-on-disk=no
add allow-address=192.168.5.0/24 disabled=no interface=ether3 store-on-disk=\
    no
add allow-address=192.168.5.0/24 disabled=no interface=jetkvm store-on-disk=\
    no
add allow-address=192.168.5.0/24 disabled=no interface=ether6 store-on-disk=\
    no
add allow-address=192.168.5.0/24 disabled=no interface=cam-front \
    store-on-disk=no
add allow-address=192.168.5.0/24 disabled=no interface=core-poe \
    store-on-disk=no
add allow-address=192.168.5.0/24 disabled=no interface=pite store-on-disk=no
add allow-address=192.168.5.0/24 disabled=no interface=u7-lite store-on-disk=\
    no
/tool graphing resource
add allow-address=192.168.5.0/24 disabled=no store-on-disk=no
/tool mac-server
set allowed-interface-list=LAN
/tool mac-server mac-winbox
set allowed-interface-list=LAN
/tool mac-server ping
set enabled=yes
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
/tool romon
# inactivated, not allowed by device-mode
set enabled=no id=00:00:00:00:00:00
/tool romon port
# inactivated, not allowed by device-mode
set [ find default=yes ] cost=100 disabled=no forbid=no interface=all
/tool sms
set allowed-number="" channel=0 polling=no port=none receive-enabled=no \
    remove-sent-sms-after-send=no sms-storage=sim
/tool sniffer
set file-limit=1000KiB file-name="" filter-cpu="" filter-direction=any \
    filter-dst-ip-address="" filter-dst-ipv6-address="" \
    filter-dst-mac-address="" filter-dst-port="" filter-interface="" \
    filter-ip-address=108.56.153.222/32 filter-ip-protocol="" \
    filter-ipv6-address="" filter-mac-address="" filter-mac-protocol="" \
    filter-operator-between-entries=or filter-port="" filter-size="" \
    filter-src-ip-address="" filter-src-ipv6-address="" \
    filter-src-mac-address="" filter-src-port="" filter-stream=no \
    filter-vlan="" max-packet-size=2048 memory-limit=100KiB memory-scroll=yes \
    only-headers=no quick-rows=20 quick-show-frame=no streaming-enabled=no \
    streaming-server=0.0.0.0:37008
/tool traffic-generator
set latency-distribution-max=100us measure-out-of-order=no \
    stats-samples-to-keep=100 test-id=0
/user aaa
set accounting=yes default-group=read exclude-groups="" interim-update=0s \
    use-radius=no
/user settings
set minimum-categories=0 minimum-password-length=0
