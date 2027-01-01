#!/bin/sh
# Run only in the disposable arm64 Ubuntu container or rootfs overlay.
set -eu
export DEBIAN_FRONTEND=noninteractive
src=$(dirname "$0")
build=$(mktemp -d)
chmod 0755 "$build"  # APT drops privileges to _apt for downloads.
cp "$src/sm7125udfps.pro" "$src/sm7125udfps_plugin.cpp" "$build/"
cd "$build"

# The plugin uses Ubuntu Qt 5 GLES. Inherit neither the phone's UBports
# feeds nor their availability when installing build tools in the chroot.
mkdir -p lists/partial
cat > ubuntu.sources <<'EOF'
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports/
Suites: noble noble-updates noble-security
Components: main universe
Architectures: arm64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
build_apt() {
    apt-get -o Dir::Etc::sourcelist="$build/ubuntu.sources" \
        -o Dir::Etc::sourceparts=- -o Dir::State::lists="$build/lists" \
        -o Acquire::Retries=3 -o Acquire::Languages=none "$@"
}
build_apt update -qq --error-on=any
build_apt install -y -qq --no-install-recommends g++ make libqt5quick5-gles \
    libqt5quickparticles5-gles qtbase5-gles-dev qtdeclarative5-dev qt5-qmake >/dev/null
qmake sm7125udfps.pro
make -j"$(nproc)"
install -m 0755 libsm7125udfps.so "$1/libsm7125udfps.so.part"
mv -f "$1/libsm7125udfps.so.part" "$1/libsm7125udfps.so"
