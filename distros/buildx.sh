
source /etc/profile
export |grep DOCKER_REG |grep -Ev "PASS|PW"
repo=registry.cn-shenzhen.aliyuncs.com
echo "${DOCKER_REGISTRY_PW_infrastSubUser2}" |docker login --username=${DOCKER_REGISTRY_USER_infrastSubUser2} --password-stdin $repo
repoHub=docker.io
echo "${DOCKER_REGISTRY_PW_dockerhub}" |docker login --username=${DOCKER_REGISTRY_USER_dockerhub} --password-stdin $repoHub

function print_time_cost(){
    local item_name=$1
    local begin_time=$2
	gawk 'BEGIN{
		print "['$item_name']本操作从" strftime("%Y年%m月%d日%H:%M:%S",'$begin_time'),"开始 ,",
		strftime("到%Y年%m月%d日%H:%M:%S",systime()) ,"结束,",
		" 共历时" systime()-'$begin_time' "秒";
	}'
}
function doBuildx(){
    local tag=$1
    local dockerfile=$2
    local latest=$3

    repo=registry-1.docker.io
    test ! -z "$REPO" && repo=$REPO #switch @gitac
    img="x11-base:$tag"
    # cache
    ali="registry.cn-shenzhen.aliyuncs.com"
    cimg="x11-base-dist-cache:$tag" #"$img-cache"
    
    compile="alpine-compile"; flux=rootfs #fluxbox
    plat="$PLAT0" #,linux/arm
    # plat="--platform linux/amd64" #dbg
    test ! -z "$ENV_PLAT" && plat=$ENV_PLAT;
    test "$plat" != "$PLAT0" && compile="${compile}-dbg"
    test "$plat" != "$PLAT0" && img="${img}-dbg"
    test "$plat" != "$PLAT0" && cimg="${cimg}-dbg"
    test "fedora" == "$dist" && plat="--platform linux/amd64,linux/arm64" # alma/fedora:无armv7
    test "opensuse|15.0" == "$dist|$dver" && plat="--platform linux/amd64,linux/arm64" #opensuse_15.0 none_armv7
    test "opensuse|15.6" == "$dist|$dver" && plat="--platform linux/amd64,linux/arm64" #opensuse_15.6 none_armv7
    test "openeuler" == "$dist" && plat="--platform linux/amd64,linux/arm64" #oe: x64/arm64 only
    test "debian|8" == "$dist|$dver" && plat="--platform linux/amd64" #dbg:pac-deb8-deps
    
    # 3.0> 3.1: none_3.0_img@dockerhub
    # test "alpine|3.1" == "$dist|$dver" && plat="--platform linux/amd64" #none: arm64,armv7
    # test "alpine|3.2" == "$dist|$dver" && plat="--platform linux/amd64" #none: arm64,armv7
    # test "alpine|3.5" == "$dist|$dver" && plat="--platform linux/amd64" #alpine_3.5: x64,arm64 ##,linux/arm64 (apk.REPO有arm64,hub.img无arm64的)
    match1=$(echo "${dver}" |grep -E "3.1$|3.2$|3.3$|3.4$|3.5$");
    test ! -z "$match1" && plat="--platform linux/amd64"
    # plat="--platform linux/amd64" #void,oe dbg
    echo "[$dist|$dver] >>> plat=$plat"

    # 提前pull,转换tag格式
    # https://github.com/openwrt/docker/pkgs/container/rootfs/versions?filters%5Bversion_type%5D=tagged
    #  https://github.com/openwrt/docker/pkgs/container/rootfs/278326848?tag=aarch64_generic-23.05.5 #OS/ARCH:2
    #  https://github.com/orgs/openwrt/packages/container/rootfs/285503940?tag=armsr-armv7-openwrt-23.05 #linux/arm_cortex-a15_neon-vfpv4
    #  https://github.com/openwrt/docker/pkgs/container/rootfs/285335808?tag=arm_cortex-a9_vfpv3-d16-openwrt-23.05 #linux/arm_cortex-a9_vfpv3-d16
    #   docker run -it --rm  --platform=linux/aarch64_generic ghcr.io/openwrt/rootfs:aarch64_generic-23.05.5 sh  ##OK @hk1box-arm64 @23.2
    #   docker run -it --rm  --platform=linux/aarch64_generic ghcr.io/openwrt/rootfs:armsr-armv8-openwrt-23.05 sh ##OK @hk1box-arm64 @23.2
    #   docker run -it --rm  --platform=linux/arm_cortex-a15_neon-vfpv4 ghcr.io/openwrt/rootfs:armsr-armv7-openwrt-23.05 sh ##err@onecloud-armv7; errCode:132
    #   docker run  --rm  --platform=linux/arm_cortex-a9_vfpv3-d16 ghcr.io/openwrt/rootfs:arm_cortex-a9_vfpv3-d16-openwrt-23.05 ##OK@onecloud-armv7;
    if [ "openwrt" == "$dist" ]; then
        # linux/aarch64_generic: 23.2_ok; hk1box_err;
        # repo1=registry.cn-shenzhen.aliyuncs.com/infrasync/openwrt-rootfs: #ghcr.io/
        repo1=registry.cn-shenzhen.aliyuncs.com/infrasync/v2025:openwrt--rootfs---
        docker pull --platform=linux/amd64 ${repo1}x86_64-openwrt-23.05
        docker pull --platform=linux/aarch64_generic ${repo1}armsr-armv8-openwrt-23.05 #aarch64_generic-openwrt-23.05
        docker pull --platform=linux/arm_cortex-a9_vfpv3-d16 ${repo1}arm_cortex-a9_vfpv3-d16-openwrt-23.05 #armsr-armv7-openwrt-23.05 #arm_cortex-a15_neon-vfpv4-openwrt-23.05
        
        dst=infrastlabs/x11-base:openwrt-rootfs
        docker tag ${repo1}x86_64-openwrt-23.05 $dst-amd64; docker push $dst-amd64
        docker tag ${repo1}armsr-armv8-openwrt-23.05 $dst-arm64; docker push $dst-arm64
        docker tag ${repo1}arm_cortex-a9_vfpv3-d16-openwrt-23.05 $dst-arm; docker push $dst-arm
    fi
    test -z "$ENV_ROOTFS" && ENV_ROOTFS=rootfs; local rootfs=$ENV_ROOTFS
    repo=$REPO_TEN_HK
    args="""
    --provenance=false 
    --build-arg COMPILE_IMG=$compile
    --build-arg REPO=$repo/
    --build-arg TYPE=$type
    --build-arg VER=$dver
    --build-arg ROOTFS=$rootfs
    --build-arg BUILDDATE=$(date +%Y-%m-%d_%H:%M:%S)
    """
      # export REPO_ALI=registry.cn-shenzhen.aliyuncs.com
      # export REPO_TEN=ccr.ccs.tencentyun.com
      # export REPO_TEN_HK=hkccr.ccs.tencentyun.com #/infrastlabs/repo1
      # export REPO_QING=dockerhub.qingcloud.com #无Area.zone分区
      ali2=$REPO_TEN_HK
    # cache="--cache-from type=registry,ref=$ali/$ns/$cimg --cache-to type=registry,ref=$ali/$ns/$cimg"
    cache="--cache-from type=registry,ref=$ali2/$ns/$cimg"
    cache="$cache --cache-to type=registry,ref=$ali2/$ns/$cimg,mode=max"
    #back to aliyun; ERROR: failed to push hkccr.ccs.tencentyun.com/infrastlabs/x11-base:core-ubuntu-22.04: failed to authorize: failed to fetch oauth token: denied: The repository infrastlabs/x11-base's tag has reached its limit(100). We invite you to use TCR, the enterprise-class container registry.
    # repo=$REPO #notes; clear split cache to: cimg="x11-base-dist-cache:$tag"
    docker buildx build --progress=plain $cache $plat $args --push -t $repo/$ns/$img -f $dockerfile . 

    ##[latest]###############
    if [ "latest" == "$latest" ]; then
      tag=${tag%%-$dver}; echo "latest-tag: $tag"
      img="x11-base:$tag"
      docker buildx build --progress=plain $cache $plat $args --push -t $repo/$ns/$img -f $dockerfile . 
    fi
}

ns=infrastlabs
ver=v51 #base-v5 base-v5-slim
type=$1; dist=$2
dver=$3; latest=$4; test -z "$dver" && dver=errVer
tag=$type-$dist-$dver

# PLAT0
PLAT0="--platform linux/amd64,linux/arm64,linux/arm"
test "$type" == "app" && PLAT0="--platform linux/amd64,linux/arm64" #app:none-armv7

# :> /tmp/.timecost #only clear @gitac
begin_time="`gawk 'BEGIN{print systime()}'`"; echo "[$tag]" $begin_time >> /tmp/.timecost
case "$dist" in
alpine|ubuntu|opensuse)
    doBuildx "$tag" src/Dockerfile.*-$dist $latest #core,app
    ;;  
*)
    doBuildx "$tag" src/oth/Dockerfile.*-$dist $latest #core only
    ;;          
esac
print_time_cost "$tag" $begin_time >> /tmp/.timecost #tee -a

exit 0
##[call:@gitac]#########################
# core
bash buildx.sh core alpine 3.19 latest
bash buildx.sh core ubuntu 20.04 
bash buildx.sh core ubuntu 22.04 latest
bash buildx.sh core voidlinux v2509 latest
bash buildx.sh core openeuler 22.03-lts-sp4
# oth
bash buildx.sh core debian 12 latest
bash buildx.sh core fedora 39 latest
# app
bash buildx.sh app alpine 3.19 latest
bash buildx.sh app ubuntu 20.04 
bash buildx.sh app ubuntu 22.04 latest
