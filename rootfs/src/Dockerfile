ARG REPO=
ARG COMPILE_IMG=alpine-compile

# 20.04> 24.04: betterThemeView #TODO: FROM --platform=linux/amd64
# 20.04[alpine_font_毛刺]  22.04[alpine_font_毛刺]  24.04 
# FROM --platform=linux/amd64 registry.cn-shenzhen.aliyuncs.com/infrastlabs/x11-base:app-ubuntu-24.04 AS ubt
# 260604: 24.04> 22.04
FROM --platform=linux/amd64 registry.cn-shenzhen.aliyuncs.com/infrasync/v2025:library--ubuntu---22.04 as ubt
ENV \
  DEBIAN_FRONTEND=noninteractive \
  LOCALE_INCLUDE="zh_CN zh_HK zh_TW en en_AU fr fr_CA pt pt_BR es ar cs de it ru nl tr is sv uk ja ko th vi"
RUN echo "Acquire {\n\
  APT::Get::Allow-Unauthenticated \"true\";\n\
  GPG::Ignore \"true\";\n\
  AllowInsecureRepositories \"true\";\n\
  AllowDowngradeToInsecureRepositories \"true\";\n\
}" > /etc/apt/apt.conf.d/skip-gpg-check-ig;
RUN export DOMAIN="mirrors.ustc.edu.cn"; \
  V2=noble; \
  target=ubuntu; \
  echo "deb http://${DOMAIN}/$target ${V2} main restricted universe multiverse" > /etc/apt/sources.list \
  && echo "deb http://${DOMAIN}/$target ${V2}-updates main restricted universe multiverse">> /etc/apt/sources.list; \
  rm -f /etc/apt/sources.list.d/*; \
    \
  # default:echo -e;
  echo "path-exclude /usr/share/doc/*\n\
path-exclude /usr/share/man/*\n\
path-exclude /usr/share/locale/*\n\
path-exclude /usr/share/info/*\n\
path-exclude /usr/share/help/*\n\
path-exclude /usr/share/lintian/*\n\
" > /etc/dpkg/dpkg.cfg.d/excludes; \
  echo $LOCALE_INCLUDE |sed "s/ /\n/g" |while read one; do echo "path-include /usr/share/locale/$one/*" >> /etc/dpkg/dpkg.cfg.d/excludes; done; \
  cat /etc/dpkg/dpkg.cfg.d/excludes; \
  rm -rf /usr/share/locale/* ; \
  \
  # ubt14.04: err apt clean; E: Invalid operation clean
  echo 'apt update -qq && apt install -yq --no-install-recommends $@ && apt clean; rm -rf /var/lib/apt/lists/*; ' > /usr/local/bin/apt.sh \
    && chmod +x /usr/local/bin/apt.sh; 
# FONT, THEME, ICON
# font-ttf: @win:msyh.zip> fonts-wqy-microhei
#  fonts-dejavu: fonts-dejavu-core fonts-dejavu-extra fonts-dejavu-mono
RUN apt.sh \
  curl wget tzdata locales \
  greybird-gtk-theme \
  fonts-dejavu fonts-wqy-microhei language-pack-gnome-zh-hans; \
  \
  ls -lh /usr/share/fonts; find /usr/share/fonts |sort |wc; \
  rm -f /usr/share/backgrounds/greybird.svg;

# split papirus-icon-theme: none@1604,1404
# bunsen-papirus-icon-theme> papirus-icon-theme; ERR: 14.04 16.04 1804?
RUN echo a.123; \
  apt.sh \
  shared-mime-info \
  papirus-icon-theme; \
  \
  # 清理ubt自带图标, keep项: hicolor 
  # locolor gnome bloom
  cd /usr/share/icons && rm -rf Humanity* ubuntu-mono* LoginIcons Tango; \
  \
  wget --no-check-certificate https://gitee.com/infrastlabs/docker-headless/raw/dev/_doc/assets/bunsen-papirus-icon-theme_10.3-2_all.deb; \
  dpkg -i bunsen-papirus-icon-theme_10.3-2_all.deb; rm -f bunsen-papirus-icon-theme_10.3-2_all.deb; \
  cd /usr/share/icons && rm -rf Papirus-Bunsen-Dark-bluegrey Papirus-Bunsen-Dark-grey Papirus-Dark Papirus-Light ePapirus; \
  \
  # Papirus left: 16x(clipit:21M) 64x(desktop:21M)
  cd /usr/share/icons/Papirus && rm -rf 18x* 22x* 24x* 32x*  48x* 64x* ; \
  ls -lh /usr/share/icons/Papirus; \
  \
  dpkg -l |grep bunsen && exit 0 || exit 1;

FROM scratch AS res
  COPY --from=ubt /usr/share/themes/Greybird /usr/share/themes/Greybird
  COPY --from=ubt /usr/share/themes/Greybird-compact /usr/share/themes/Greybird-compact
  COPY --from=ubt /usr/share/themes/Greybird-dark /usr/share/themes/Greybird-dark
  COPY --from=ubt /usr/share/icons/Papirus /usr/share/icons/Papirus
  COPY --from=ubt /usr/share/icons/Papirus-Bunsen-bluegrey /usr/share/icons/Papirus-Bunsen-bluegrey
  COPY --from=ubt /usr/share/icons/Papirus-Bunsen-grey /usr/share/icons/Papirus-Bunsen-grey
  # powerline-fonts @files2
  # COPY --from=ubt /usr/share/fonts/DejaVuSansMono /usr/share/fonts/DejaVuSansMono
  COPY --from=ubt /usr/share/fonts/truetype/wqy /usr/share/fonts/truetype/wqy
  COPY --from=ubt /etc/fonts /etc/fonts
  # locale_ubt: /usr/sbin/locale-gen,update-locale; /etc/default/locale
  COPY --from=ubt /usr/share/locale /usr/share/locale
  COPY --from=ubt /usr/share/i18n /usr/share/i18n
  COPY --from=ubt /usr/sbin/locale-gen /usr/sbin/locale-gen
  COPY --from=ubt /usr/sbin/update-locale /usr/sbin/update-locale
  COPY --from=ubt /etc/locale.gen /etc/locale.gen
  COPY --from=ubt /etc/default/locale /etc/default/locale
  #COPY --from=ubt /usr/share/
  # 261117-mime
  COPY --from=ubt /usr/share/mime /usr/share/mime
  # 2026-11-29: xlunch 默认字体 OpenSans-Regular/10(兜底 DejaVuSans/10) 走 fontconfig,
  #   rootfs 无 DejaVuSans/OpenSans(只有 wqy+DejaVuSansMono) -> "Font could not be loaded"。
  #   拷 ubt 已装的 fonts-dejavu(常规 DejaVuSans) 进 res -> 运行时 cp 到 /usr/share/fonts,
  #   fontconfig 自动扫到 -> xlunch 兜底 DejaVuSans/10 解析。
  COPY --from=ubt /usr/share/fonts/truetype/dejavu /usr/share/fonts/truetype/dejavu
  # 2026-11-29 4.3.9: xlunch 退出码 69(LOCALEERROR)。libX11(带 XKB) XSetLocaleModifiers 走
  #   _XkbSetLocaleModifiers 读 /usr/share/X11/locale/{locale.alias,locale.dir} 解析 locale,
  #   rootfs 缺该目录(ubt 由 libx11-data 提供,189 文件) -> 返 NULL -> xlunch main.c:524 exit(69)。
  #   实测部署该目录后 69 -> 137(跑进主循环)。注: 与上方 /usr/share/locale(glibc locale.alias) 无关。
  COPY --from=ubt /usr/share/X11/locale /usr/share/X11/locale


##FROM.ARG: must @top
# ARG REPO=
# ARG COMPILE_IMG=alpine-compile
# FROM registry.cn-shenzhen.aliyuncs.com/infrastlabs/x11-base:${COMPILE_IMG} AS bin2
FROM ${REPO}infrastlabs/x11-base:${COMPILE_IMG} AS bin2
FROM --platform=linux/amd64 registry.cn-shenzhen.aliyuncs.com/infrasync/v2025:library--alpine---3.13.12 AS files1
  # files1: 三方文件, files2: src编译
  # xz-utils > xz
  ARG TARGETPLATFORM
  RUN sed -i "s^dl-cdn.alpinelinux.org^mirrors.tuna.tsinghua.edu.cn^g" /etc/apk/repositories; \
    apk add bash curl xz tar
  RUN \
  # test -z "$(echo $TARGETPLATFORM |grep arm)" && arch=amd64 || arch=arm64; \
  case ${TARGETPLATFORM} in \
    "linux/amd64")  arch=amd64    ;; \
    "linux/arm64")  arch=arm64     ;; \
    "linux/arm/v7") arch=armhf   ;; \
    "linux/arm/v6") arch=armel   ;; \
    "linux/386")    arch=NONE_i386 ;; \
  esac; \
  # http://www.taodudu.cc/news/show-1624185.html?action=onClick
  # armhf php环境搭建,armel、armhf 和 arm64 区别选择
  #  1.在一些社区的支持下，armhf目前已经得到了很大的发展。像Ubuntu，已经计划在之后的发行版中放弃armel，转而支持armhf编译的版本。正如目前依然很火热的Raspberry Pi(ARM11)，由于ubuntu只支持armv7架构的编译，Raspberry Pi将不能直接安装ubuntu系统。而 BB Black(Cortex-A8)和 Cubietruct(Cortex-A7)则同时支持ubuntu的armel与armhf的编译。
  #  2.armhf的开启需要硬件的支持，在Debian的wiki上要求 ARMv7 CPU、Thumb-2 指令集以及 VFP3D16 浮点处理器
  export third=/rootfs/usr/local/static/3rd; mkdir -p $third/sbin $third/bin; \
  \
  # tini armel, armhf
  # https://github.com/krallin/tini/releases/download/v0.19.0/tini-static-amd64 @20200420
  curl -o $third/sbin/tini -k -fSL https://github.com/krallin/tini/releases/download/v0.19.0/tini-static-$arch; chmod +x $third/sbin/tini; \
  #gosu-1.10_1.23MB @Sep 29, 2016;  1.16_2.25MB @Dec 20, 2022; armel, armhf ==> use: su-exec
  # https://github.com/tianon/gosu/issues/93 ##err-with-qemu; >> ok with 1.14+; 1.17@Nov 3, 2023
  # https://github.com/tianon/gosu/releases/download/1.17/gosu-amd64
  # curl -o $third/bin/gosu -k -fSL https://github.com/tianon/gosu/releases/download/1.17/gosu-$arch; chmod +x $third/bin/gosu; \
  \
  echo a.1; \
  # https://github.com/mikefarah/yq/releases/download/v4.54.3/yq_linux_arm64 @20261109
  case ${TARGETPLATFORM} in \
    "linux/amd64")  arch=amd64    ;; \
    "linux/arm64")  arch=arm64     ;; \
    "linux/arm/v7") arch=arm   ;; \
    "linux/arm/v6") arch=armeb   ;; \
    "linux/386")    arch=NONE_i386 ;; \
  esac; \
  # yq v4.44.3> 4.54.3
  curl -o $third/bin/yq -k -fSL https://github.com/mikefarah/yq/releases/download/v4.54.3/yq_linux_$arch; chmod +x $third/bin/yq; \
  # upx
  # https://github.com/upx/upx/releases/download/v4.2.2/upx-4.2.2-arm64_linux.tar.xz #ok;
  # https://github.com/upx/upx/releases/download/v5.3.1/upx-5.3.1-amd64_linux.tar.xz @20261126
  file=upx-5.3.1-${arch}_linux.tar.xz; \
  cd /tmp; curl -fSL -k -O https://github.com/upx/upx/releases/download/v5.3.1/$file; \
  upack=/tmp/unpack-upx; mkdir -p $upack; tar -Jxf $file -C $upack --strip-components 1; \
  \cp -a $upack/upx $third/bin/; rm -rf $file $upack; $third/bin/upx -V; \
  # 261130: files1 跑 amd64(见 FROM), 压缩upx须amd64(目标arch upx在amd64宿主不能执行); 目标arch upx仍shipped(上方), amd64 upx给clear.sh(UPX_BIN=/tmp/upx-amd64)
  file=upx-5.3.1-amd64_linux.tar.xz; \
  cd /tmp; curl -fSL -k -O https://github.com/upx/upx/releases/download/v5.3.1/$file; \
  upack=/tmp/unpack-upx-amd64; mkdir -p $upack; tar -Jxf $file -C $upack --strip-components 1; \
  \cp -a $upack/upx /tmp/upx-amd64; rm -rf $file $upack; /tmp/upx-amd64 -V; \
  # curl-static
  # https://github.com/moparisthebest/static-curl/releases/download/v7.69.1/curl-aarch64
  # https://github.com/moparisthebest/static-curl/releases/download/v8.21.0/curl-amd64 @20260718
  case ${TARGETPLATFORM} in \
    "linux/amd64")  arch=amd64    ;; \
    "linux/arm64")  arch=aarch64  ;; \
    "linux/arm/v7") arch=armv7    ;; \
    "linux/arm/v6") arch=NONE_v6  ;; \
    "linux/386")    arch=i386     ;; \
  esac; \
  dst=$third/bin/curl; \
  curl -o $dst -k -fSL github.com/moparisthebest/static-curl/releases/download/v8.21.0/curl-$arch; chmod +x $dst; \
  # 24.8.20: +undock
  # https://github.com/crazy-max/undock/releases/download/v0.8.0/undock_0.8.0_linux_amd64.tar.gz
  # https://github.com/crazy-max/undock/releases/download/v0.15.0/undock_0.15.0_linux_amd64.tar.gz @20261123
  case ${TARGETPLATFORM} in \
    "linux/amd64")  arch=amd64      ;; \
    "linux/arm64")  arch=arm64      ;; \
    "linux/arm/v7") arch=armv7      ;; \
    "linux/arm/v6") arch=NONE_v6    ;; \
    "linux/386")    arch=NONE_i386  ;; \
  esac; \
  file=undock_0.15.0_linux_$arch.tar.gz; \
  cd /tmp; curl -O -k -fSL https://github.com/crazy-max/undock/releases/download/v0.15.0/$file; \
  upack=/tmp/unpack-undock; mkdir -p $upack; tar -zxf $file -C $upack; \
  \cp -a $upack/undock $third/bin/; rm -rf $file $upack; \
  # bash-static
  # https://github.com/robxu9/bash-static/releases/download/5.2.015-1.2.3-2/bash-linux-x86_64 @20230411
  case ${TARGETPLATFORM} in \
    "linux/amd64")  arch=x86_64    ;; \
    "linux/arm64")  arch=aarch64  ;; \
    "linux/arm/v7") arch=armv7    ;; \
    "linux/arm/v6") arch=armv6  ;; \
    "linux/386")    arch=i386     ;; \
  esac; \
  dst=$third/bin/bash; \
  curl -o $dst -k -fSL https://github.com/robxu9/bash-static/releases/download/5.2.015-1.2.3-2/bash-linux-$arch; chmod +x $dst; \
  # validate: ref quickstart-dockerfile//env-sdk/ubt20
  export PATH=$third/sbin/:$third/bin/:$PATH; \
  # gosu -v; 
  set -e; yq --version; tini --version; undock --version; 

  COPY --from=bin2 /rootfs /rootfs/
  # RUN rm -rf /rootfs/usr/local/xrdp /rootfs/usr/local/tigervnc
  ADD src/static/clear /tmp/static-clear
  RUN \
    rm -rf /rootfs/usr/local/static/.logs; \
    export UPX_BIN=/tmp/upx-amd64; bash /tmp/static-clear/clear.sh
  


FROM registry.cn-shenzhen.aliyuncs.com/infrasync/v2025:library--alpine---3.13.12 AS files2
  ARG TARGETPLATFORM
  RUN sed -i "s^dl-cdn.alpinelinux.org^mirrors.tuna.tsinghua.edu.cn^g" /etc/apk/repositories; \
    apk add bash curl wget git
  # webhookd, noVNC
  # https://gitee.com/infrastlabs/fk-webhookd/releases/download/v22.08.18/webhookd.tar.gz
  # https://gitee.com/infrastlabs/fk-webhookd/releases/download/v22.08.18/webhookd-armv7.tar.gz
  # 23.12.5: ee's rediret, curl>> wget
  # https://gitee.com/infrastlabs/fk-webhookd/releases/download/v22.08.18/webhookd-arm64.tar.gz
  # https://foruda.gitee.com/attach_file/1667578886414239989/webhookd-arm64.tar.gz?token=8d25d71a91c2a74f6a4998ee8bef8f1c&ts=1701787483&attname=webhookd-arm64.tar.gz
  RUN echo a.125; \
    test -z "$(echo $TARGETPLATFORM |grep arm)" && file=webhookd.tar.gz || file=webhookd-arm64.tar.gz; \
    # test -z "$(echo $TARGETPLATFORM |grep arm/v7)" || arch=ARM64v7; \
    case ${TARGETPLATFORM} in \
      "linux/amd64")  arch=    ;; \
      "linux/arm64")  arch=-arm64     ;; \
      "linux/arm/v7") arch=-armv7   ;; \
      "linux/arm/v6") arch=NONE_ARMv6   ;; \
      "linux/386")    arch=NONE_i386 ;; \
    esac; \
    file=webhookd${arch}.tar.gz; \
    cd /tmp; wget --no-check-certificate https://gitee.com/infrastlabs/fk-webhookd/releases/download/v22.08.18/$file; \
    hookd=/rootfs/usr/local/webhookd; mkdir -p $hookd; tar -zxvf $file -C $hookd; rm -f $file; \
    # webhookd if not amd64: -arm64, armv7
    test -z "$(echo $TARGETPLATFORM |grep amd64)" && mv $hookd/webhookd* $hookd/webhookd; \
    sed -i 's^cmd="go run ./"^cmd=./webhookd^g' $hookd/run.sh; \
    sed -i "s^\$cmd^exec \$cmd^g" /rootfs/usr/local/webhookd/run.sh; \
    \
    # https://gitee.com/infrastlabs/fk-webhookd/releases/download/v22.08.18/v1.3.0.tar.gz #https://github.com/novnc/noVNC/archive
    # curl -k -O -fSL >> wget
    cd /rootfs/usr/local/webhookd/static; \
    file=v1.3.0.tar.gz; wget --no-check-certificate https://gitee.com/infrastlabs/fk-webhookd/releases/download/v22.08.18/$file; \
    find |sort |wc; \
    bash down_vnc.sh; rm -f $file; \
    \
    # test -s /rootfs/usr/local/webhookd/webhookd || exit 1; \
    # test -s /rootfs/usr/local/webhookd/static/noVNC-1.3.0/vnc.html || exit 1;
    # fonts: DejaVuSansMono
    git clone https://gitee.com/g-system/fk-fonts /tmp/powerline-fonts; \
    dst=/rootfs/usr/share/fonts/DejaVuSansMono; \
    mkdir -p $dst; \cp -a /tmp/powerline-fonts/DejaVuSansMono/*.ttf $dst/; \
    \
    # 261027: +awm
    case ${TARGETPLATFORM} in \
      "linux/amd64")  arch=amd64    ;; \
      "linux/arm64")  arch=arm64    ;; \
      "linux/arm/v7") arch=armv7    ;; \
      "linux/arm/v6") arch=NONE_ARMv6  ;; \
      "linux/386")    arch=NONE_i386   ;; \
    esac; \
    file=awm-static-musl-261027-010604-v4.3-1846-2482db9-${arch}.tar.gz; \
    cd /tmp; curl -Ok -fSL https://github.com/infrastlabs/fk-awm/releases/download/v2610/$file; \
    tar -zxf $file -C /rootfs/; rm -f $file; \
    du -sh /rootfs/usr/local/static/*; \
    \
    # link bin,sbin
    rfs=/rootfs/; mkdir -p ${rfs}usr/bin ${rfs}usr/sbin; \
    cd ${rfs}; echo -e "\n[link] ${rfs}usr/sbin/ ${rfs}usr/bin/"; \
    find usr/local/static -type f |grep -Ev "/\.dotfiles/" |grep -E "/bin/|/sbin/" |sort | \
      while read one; do du -sh $one; t=${one%/*}; ln -s /$one usr/${t##*/}/; done; \
    exit 0;
  
  COPY src/*.sh /rootfs/
  # ADD src/dot /rootfs/etc/skel
  # ADD src/bin /rootfs/usr/bin
  ADD src/etc /rootfs/etc
  RUN chmod +x /rootfs/*.sh;
  ARG NOCACHE
  RUN echo "NOCACHE=${NOCACHE}"; \
    dst=/rootfs/usr/local/static/.dotfiles; \
    mkdir -p $dst; git clone --depth=1 https://gitee.com/infrastlabs/dotfiles.git $dst; \
    \
    # 261027: +awm
    cfg=$dst/.artwork-main/.config; mkdir -p $cfg/; rm -rf $cfg/awesome; \
    git clone https://gitee.com/g-system/fk-awm-theme $cfg/awesome; \
    exit 0; 

# FROM busybox:1.36.1
# FROM ubuntu:20.04
# FROM alpine:3.13.12
# FROM registry.cn-shenzhen.aliyuncs.com/infrasync/v2025:library--alpine---3.13.12
FROM registry.cn-shenzhen.aliyuncs.com/infrasync/v2025:library--alpine---3.12
# https://www.jakehu.me/2021/alpine-mirrors/
# domain="mirrors.ustc.edu.cn"
# domain="mirrors.aliyun.com";
# mirrors.tuna.tsinghua.edu.cn
RUN \
  sed -i "s^dl-cdn.alpinelinux.org^mirrors.tuna.tsinghua.edu.cn^g" /etc/apk/repositories
  # ca-certificates tzdata 
  #  bash-completion coreutils busybox-extras 
  # xterm :/usr/share/applications/{xterm,uxterm}
  # ping: @busybox / @iputils-ping
  # alpine312-none: iproute2-ss
RUN echo 123; \
  apk add --no-cache \
  bash curl wget \
  sed grep gawk findutils sudo tree unzip procps htop \
  expect shadow \
  jq sysstat lame net-tools \
  tar gzip \
  ; \
  chmod u+s /bin/ping;
# fontconfig>> ttf-dejavu
# RUN apk add --no-cache \
#   ttf-dejavu

# 拆分包体与配置项两块，免频繁变动基础包
# HEADLESS
COPY --from=files1 /rootfs /rootfs/files1
COPY --from=files2 /rootfs /rootfs/files2
COPY --from=res / /rootfs/res_ubt_share

ENV \
  TERM=xterm \
  SHELL=/bin/bash
  # 默认约定
#   L="en_US" \
#   TZ="Asia/Shanghai"

RUN \
  # avoid awm's err
  mkdir -p /usr/share/X11/xkb; \
  echo -e "\n\
cp -a /rootfs/files1/* /; \n\
cp -a /rootfs/files2/* /; \n\
cp -a /rootfs/res_ubt_share/* /; \n\
bash /xconf.sh core;\n\
touch /rootfs/.core-init-lock\n\
" > /rootfs/.core-init
# # tini: https://www.5axxw.com/wiki/content/01ppi2
# ENTRYPOINT ["/sbin/tini","--"]
CMD ["bash", "-c", "test -f /rootfs/.core-init-lock || bash /rootfs/.core-init;  exec /entry.sh"]
# Set multiple labels at once, author,builtdate
ARG BUILDDATE
LABEL \
  github.com.infrastlabs.docker-x11base.vendor=Infrastlabs \
  github.com.infrastlabs.docker-x11base.release="prod" \
  github.com.infrastlabs.docker-x11base.version="v26.11" \
  github.com.infrastlabs.docker-x11base.maintainer="sam <sldevsir@126.com>" \
  github.com.infrastlabs.docker-x11base.builtdate="$BUILDDATE"
  # github.com.infrastlabs.docker-x11base.builtdate="$(date -u +'%Y-%m-%d %H:%M:%S')"
