#!/bin/bash
cur=$(cd "$(dirname "$0")"; pwd)

# clear ###########################################
cat $cur/usr-local-static-dir.txt |grep -Ev "^#|^$" |while read one; do
  rm -rf /rootfs/$one
  test "0" != "$?" && echo "ERR: r -rf /rootfs/$one"
done
# ERR: r -f /rootfs//usr/local/static/feh/share/man/man1/feh.1# bash-5.2# find /usr/local/static/xlunch/ -type f |sort
cat $cur/*file*.txt |grep -Ev "^#|^$" |cut -d'#' -f1 |awk '{print $1}' |while read one; do
  rm -f /rootfs/$one
  test "0" != "$?" && echo "ERR: r -f /rootfs/$one"
done
# clear emp dir
c1=$(find /rootfs/usr/local/static/ -type d -empty |grep -Ev "/\.dotfiles/" |sort |wc -l) #cnt
# find /rootfs/usr/local/static/ -type d -empty |grep -E "/lib/|/include/|/share/" |sort |while read one; do rm -rf $one; done
# 原理：find 默认按深度优先遍历（先处理子目录再处理父目录），-delete 会自动启用 -depth。所以：
#   1.先删掉最深的空目录
#   2.父目录因子目录被删而变空
#   3.find 继续判断父目录是否为空，是则删除
#   4.一直向上，直到不空为止
#   不想删目标根目录，加 -mindepth 1
find /rootfs/usr/local/static/ -mindepth 1 -type d -empty -delete ##找出指定目录下的所有空目录删掉，如上层还空则也删
sync #sync avoid del-fs-view cache;
c2=$(find /rootfs/usr/local/static/ -type d -empty |grep -Ev "/\.dotfiles/" |sort |wc -l) #view
echo "==EMP DIR CLEAR: ff.cnt:$c1 new.cnt:$c2"

# upx ###########################################
# 261130: UPX_BIN 可env覆盖(默认shipped的3rd/bin/upx); files1 跑amd64时注入 /tmp/upx-amd64
UPX_BIN=${UPX_BIN:-/rootfs/usr/local/static/3rd/bin/upx}
ln -s "$UPX_BIN" /bin/upx
upx -V
# root@tenvm2:/usr/local/static/3rd# tree -h
# |-- [4.0K]  bin
# |   |-- [1.2M]  gosu
# |   |-- [550K]  upx
# |   `-- [9.3M]  yq
# `-- [4.0K]  sbin
#     |-- [ 13M]  frpc
#     |-- [ 15M]  frps
#     `-- [ 24K]  tini
mkdir -p /rootfs/usr/local/static/.report
ulog=/rootfs/usr/local/static/.report/_upx.log; : > $ulog
find /rootfs/usr/local/static -type f |grep -E "/sbin/|/bin/|/libexec/" |grep -v "/3rd/bin/upx" |sort |while read one; do
  # 只 upx ELF 二进制；脚本(shebang #!)跳过——UPX --shell 压 bash/sh 脚本运行会坏(genentries 报 can: command not found)
  # 纯 bash 内置判文件头魔数(零外部命令, 不依赖 file/od): read -N4 读前4字节, = \177ELF 才是 ELF
  magic=""; IFS= read -r -N4 magic < "$one" 2>/dev/null || true
  test "$magic" = "$(printf '\177ELF')" || { echo -e "\n[skip script] $one"; continue; }
  s1=$(du -sh $one |awk '{print $1}')
  upx -7 $one > /dev/null 2>&1 #-7: ref webhookd
  s2=$(du -sh $one |awk '{print $1}')
  echo "[upx] $one {$s1>$s2}" >> $ulog
done

# link-bin,sbin applications,desktop-directories,dbus-1/services##################
  rm -rf  /rootfs/usr/bin /rootfs/usr/sbin
  rfs=/rootfs/; mkdir -p ${rfs}usr/bin ${rfs}usr/sbin
  cd ${rfs}; echo -e "\n[link] ${rfs}usr/sbin/ ${rfs}usr/bin/"
  find usr/local/static -type f |grep -Ev "/\.dotfiles/" |grep -E "/bin/|/sbin/" |sort | \
    while read one; do du -sh $one; t=${one%/*}; ln -s /$one usr/${t##*/}/; done
  # link usr/share/applications
  mkdir -p usr/share/applications; \
  find usr/local/static/ -type f |grep "/applications/" |grep -E "\.desktop$" |sort | \
    while read one; do ln -s /$one usr/share/applications/; done; 
  # link usr/share/desktop-directories (261130: OpenWith 分组名——.directory 里才有组标题 Name=)
  mkdir -p usr/share/desktop-directories; \
  find usr/local/static/ -type f |grep "/desktop-directories/" |grep -E "\.directory$" |sort | \
    while read one; do ln -s /$one usr/share/desktop-directories/; done; 
  # link usr/share/dbus-1/services (261205: engrampa 单实例/远程转发——dbus-daemon 只扫 /usr/share/dbus-1/services/)
  mkdir -p usr/share/dbus-1/services; \
  find usr/local/static/ -type f |grep "/dbus-1/services/" |grep -E "\.service$" |sort | \
    while read one; do ln -s /$one usr/share/dbus-1/services/; done;

# link-openbox-theme ###########################################
find  /rootfs/usr/local/static/openbox/share/ -type d |grep openbox-3 |while read one; do
  one=$(echo $one |sed "s^/rootfs^^g"); 
  dst=$(echo $one |sed "s^local/static/openbox/^^g"); 
  # dst-not-exist: 56.08 ln: /rootfs/usr/share/themes/Clearlooks-Olive/openbox-3: No such file or directory
  dst=/rootfs$dst
  mkdir -p $dst; rm -rf $dst;
  test "0" != "$?" && echo "ERR: r -rf $dst"
  ln -s $one $dst #link
done

exit 0
