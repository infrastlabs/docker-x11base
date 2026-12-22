#!/bin/sh
export IBUS_PANEL_DEBUG=1
exec /rootfs/files1/usr/local/static/ibus/libexec/ibus-panel "$@" >> /home/headless/panel-boot.log 2>&1
