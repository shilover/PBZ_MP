#!/bin/sh
# §325 旧服务器上给排位合并用的受限入口：root 的 authorized_keys 里那把同步钥匙写成
#   command="/usr/local/sbin/pbz-ranked-sync-remote",restrict ssh-ed25519 AAAA… pbz-ranked-sync
# 这把钥匙只能做两件事：get = 读 ranked.json；put = 从 stdin 收一份合并文件放成 ranked.json.inbox.json（服务器 2 秒内收下）
D=/var/lib/pbz-lobby
case "$SSH_ORIGINAL_COMMAND" in
    get) exec cat "$D/ranked.json" ;;
    put)
        umask 022
        head -c 4000000 > "$D/ranked.json.inbox.json.tmp" || exit 1
        chown pbzlobby:pbzlobby "$D/ranked.json.inbox.json.tmp"
        mv -f "$D/ranked.json.inbox.json.tmp" "$D/ranked.json.inbox.json"
        ;;
    *) echo "only get / put" >&2; exit 1 ;;
esac
