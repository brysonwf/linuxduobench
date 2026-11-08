#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Build and install OpenSnitch (per-app firewall: approve / deny prompts) on the phone's postmarketOS
# (docs/research/workbench/firewall.md). Alpine has no package (checked edge/testing aarch64, 2026-11-07), so: the
# daemon (Go) is built on the phone from the release source; the UI (Python + PyQt6) is installed from its source tree.
# Needs a kernel with NFQUEUE + the proc connector (duo.config "support a per-app firewall", kernel series 61+).
# Run from the PC (Git Bash), phone on pmOS with SSH + Wi-Fi. It builds fetched outside code: the phone's owner runs it.
# usage: sh tools/linux/firewall/duo-opensnitch-build-pmos.sh [phone-ip]
# Undo: rc-service opensnitchd stop; rc-update del opensnitchd; rm -f /usr/local/bin/opensnitchd /etc/init.d/opensnitchd
set -e
AL=artifacts/local; [ -d $AL ] || AL="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/../artifacts/local"
H=root@${1:-169.254.66.1}; K=${DUO_KEY:-$AL/duo}; V=${OPENSNITCH_VERSION:-1.8.0}
O="-i $K -o ConnectTimeout=5 -o ServerAliveInterval=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
D=$(dirname "$0")
T=$AL/opensnitch-$V.tar.gz
[ -s $T ] || curl -fL -o $T https://github.com/evilsocket/opensnitch/archive/refs/tags/v$V.tar.gz
echo "source: opensnitch v$V $(md5sum $T | cut -c1-8)"
ssh $O $H "zcat /proc/config.gz 2>/dev/null | grep -q '^CONFIG_NETFILTER_NETLINK_QUEUE=y' || [ -d /sys/module/nfnetlink_queue ] || ls /proc/net/netfilter/nfnetlink_queue >/dev/null 2>&1 ||
  { echo 'kernel without NFQUEUE: boot kernel series 61+ first'; exit 1; }"
cat $T | ssh $O $H "cat > /var/tmp/opensnitch-$V.tar.gz"
tr -d '\r' < $D/opensnitchd.initd | ssh $O $H 'cat > /var/tmp/opensnitchd.initd'
# the build block is copied to the phone first, then run with stdin from /dev/null (dropbear drops long commands, and
# a block piped into sh is eaten by the first command that reads stdin, e.g. apk add)
cat <<EOF | ssh $O $H 'cat > /var/tmp/os-build.sh'
set -e
apk add -q go make protobuf-dev protoc libnetfilter_queue-dev libpcap-dev git \
  python3 py3-pip py3-pyqt6 py3-grpcio py3-protobuf py3-slugify py3-packaging qt6-qtbase-sqlite > /var/tmp/os-apk.log 2>&1 ||
  { tail -5 /var/tmp/os-apk.log; exit 1; }
cd /var/tmp; rm -rf opensnitch-src; mkdir opensnitch-src; tar -xzf opensnitch-$V.tar.gz -C opensnitch-src --strip-components=1
export GOPATH=/var/tmp/go GOCACHE=/var/tmp/go-cache PATH=\$PATH:/var/tmp/go/bin
go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.6 > /var/tmp/os-gen.log 2>&1
go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@v1.5.1 >> /var/tmp/os-gen.log 2>&1 || { tail -5 /var/tmp/os-gen.log; exit 1; }
cd /var/tmp/opensnitch-src/proto && make ../daemon/ui/protocol/ui.pb.go > /var/tmp/os-proto.log 2>&1 || make > /var/tmp/os-proto.log 2>&1 ||
  { tail -10 /var/tmp/os-proto.log; exit 1; }
cd /var/tmp/opensnitch-src/daemon && go build -o /var/tmp/opensnitchd . > /var/tmp/os-build.log 2>&1 || { tail -20 /var/tmp/os-build.log; exit 1; }
install -m 755 /var/tmp/opensnitchd /usr/local/bin/opensnitchd
mkdir -p /etc/opensnitchd/rules
cp -n /var/tmp/opensnitch-src/daemon/default-config.json /etc/opensnitchd/default-config.json
cp -n /var/tmp/opensnitch-src/daemon/system-fw.json /etc/opensnitchd/system-fw.json 2>/dev/null || true
install -m 755 /var/tmp/opensnitchd.initd /etc/init.d/opensnitchd
# UI: protocol stubs + the Python package (PyQt6 from Alpine, the rest pure Python)
cd /var/tmp/opensnitch-src/ui && python3 -m grpc_tools.protoc -I../proto --python_out=opensnitch/proto --grpc_python_out=opensnitch/proto ../proto/ui.proto 2>/dev/null || true
pip install --break-system-packages --no-deps --prefix=/usr/local . > /var/tmp/os-ui.log 2>&1 || { tail -10 /var/tmp/os-ui.log; exit 1; }
echo "opensnitchd: \$(/usr/local/bin/opensnitchd -version 2>&1 | head -1)"
echo "ui: \$(ls /usr/local/bin/opensnitch-ui 2>/dev/null || echo missing)"
EOF
ssh $O $H 'sh /var/tmp/os-build.sh < /dev/null'
echo "built. Not enabled yet: start it with 'rc-service opensnitchd start' and the UI with 'opensnitch-ui' in the Phosh session."
