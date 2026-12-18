#!/bin/sh
set -eu

SOCK_DIR="/var/run/fnos-gateway"
SOCK_PATH="${SOCK_DIR}/app.sock"

mkdir -p "${SOCK_DIR}"
# 清理可能残留的旧 Unix Socket 文件，防止 Nginx 绑定失败
rm -f "${SOCK_PATH}"

# 确保飞牛统一网关进程（非 root 用户）具备连接 Unix Socket 的读写权限
umask 0000

nginx -g "daemon off;" &
NGINX_PID=$!

cleanup() {
    kill -TERM "${NGINX_PID}" 2>/dev/null || true
    wait "${NGINX_PID}" 2>/dev/null || true
    rm -f "${SOCK_PATH}"
}
trap cleanup INT TERM

(
    i=0
    while [ "${i}" -lt 100 ]; do
        if [ -S "${SOCK_PATH}" ]; then
            chmod 0666 "${SOCK_PATH}" 2>/dev/null || true
            break
        fi
        i=$((i + 1))
        sleep 0.1
    done
) &

wait "${NGINX_PID}"
STATUS=$?
rm -f "${SOCK_PATH}"
exit "${STATUS}"
