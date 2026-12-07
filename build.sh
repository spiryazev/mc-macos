#!/bin/bash
# Сборка Midnight Commander для macOS из официальных исходников, без Homebrew и MacPorts.
#
# Скачивает mc и всё, что ему нужно (glib, slang, libintl из gettext, pkgconf), проверяет
# архивы по SHA256 из versions.sh и собирает библиотеки статически, поэтому готовый mc
# зависит только от системных библиотек macOS.
#
# Режимы:
#   ./build.sh
#       Переносимый пакет dist/mc-<версия>-macos-<арх>.tar.gz с установщиком.
#       Распаковывается и ставится в любую папку. На исходники mc накладываются патчи из
#       patches/: переносимость (relocatable) и вход по SFTP стандартными ключами ~/.ssh.
#
#   ./build.sh --prefix ~/.local/opt/mc [--no-patch]
#       Сразу установить mc в указанную папку, как обычный «configure && make install».
#       С --no-patch исходники mc собираются без каких-либо правок.
#
# Прочие опции:
#   --arch A     собрать под arm64 или x86_64 (по умолчанию — под этот Mac);
#                под чужую архитектуру собирается кросс-компиляцией, Rosetta не нужна
#   --universal  собрать arm64 и x86_64 и склеить в один бинарник для любого Mac;
#                заодно в dist/ кладутся отдельные архивы под arm64 и под x86_64
#   --jobs N     число параллельных задач make/ninja (по умолчанию — число ядер)
#   --clean      удалить build/ (скачанное, промежуточные файлы) и выйти
#   -h, --help   эта справка
#
# Переменные окружения:
#   MACOSX_DEPLOYMENT_TARGET  минимальная версия macOS для бинарника (по умолчанию 13.0)
#
# Нужно: Xcode или Command Line Tools (xcode-select --install), curl, python3 (входит в CLT).

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=versions.sh
. "$ROOT/versions.sh"

BUILD="$ROOT/build"
DL="$BUILD/downloads"
VENV="$BUILD/venv"
DIST="$ROOT/dist"
TOOLS="$BUILD/tools"          # pkgconf — инструмент сборки, всегда под этот Mac
# Каталоги под конкретную архитектуру задаются в set_arch_dirs.
SRC="" DEPS="" LOGS="" STAGE=""

# Условный префикс переносимой сборки. Бинарник заменяет его на свой каталог при запуске
# (см. mc_reloc_path в патче), а install.sh — на путь установки в текстовых файлах.
PLACEHOLDER="/opt/__mc_reloc_prefix__"

PREFIX=""
APPLY_PATCH=1
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
NATIVE_ARCH="$(uname -m)"
ARCH="$NATIVE_ARCH"
UNIVERSAL=0

usage() { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) PREFIX="${2:?после --prefix нужен путь}"; shift 2 ;;
        --prefix=*) PREFIX="${1#*=}"; shift ;;
        --no-patch) APPLY_PATCH=0; shift ;;
        --arch) ARCH="${2:?после --arch нужно arm64 или x86_64}"; shift 2 ;;
        --arch=*) ARCH="${1#*=}"; shift ;;
        --universal) UNIVERSAL=1; shift ;;
        --jobs) JOBS="${2:?после --jobs нужно число}"; shift 2 ;;
        --jobs=*) JOBS="${1#*=}"; shift ;;
        --clean) rm -rf "$BUILD"; echo "Удалено: $BUILD"; exit 0 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Неизвестная опция: $1 (см. --help)" >&2; exit 1 ;;
    esac
done

case "$ARCH" in
    arm64|x86_64) ;;
    *) echo "Неизвестная архитектура: $ARCH (нужно arm64 или x86_64)" >&2; exit 1 ;;
esac
if [ "$UNIVERSAL" = 1 ] && [ -n "$PREFIX" ]; then
    echo "--universal собирает пакет и не сочетается с --prefix." >&2
    exit 1
fi
if [ "$APPLY_PATCH" = 0 ] && [ -z "$PREFIX" ]; then
    echo "--no-patch имеет смысл только вместе с --prefix: без патча mc не переносим." >&2
    exit 1
fi
if [ -n "$PREFIX" ]; then
    case "$PREFIX" in
        "~"/*) PREFIX="$HOME/${PREFIX#"~/"}" ;;
        /*) ;;
        *) PREFIX="$(pwd)/$PREFIX" ;;
    esac
fi

step() { printf '\n==> %s\n' "$*"; }

triple() { if [ "$1" = arm64 ]; then echo aarch64-apple-darwin; else echo x86_64-apple-darwin; fi; }

# Каталоги сборки под архитектуру. Под «чужую» архитектуру собираем кросс-компиляцией:
# autotools получают --build/--host, meson — cross-файл. Запускать x86_64-код не нужно.
set_arch_dirs() {
    SRC="$BUILD/$ARCH/src"
    DEPS="$BUILD/$ARCH/deps"
    LOGS="$BUILD/$ARCH/logs"
    STAGE="$BUILD/$ARCH/stage"
    HOST_ARGS=""
    MESON_CROSS=""
    if [ "$ARCH" != "$NATIVE_ARCH" ]; then
        HOST_ARGS="--build=$(triple "$NATIVE_ARCH") --host=$(triple "$ARCH")"
    fi
}

# Компилятор под целевую архитектуру (pkgconf собирается отдельно, под этот Mac).
use_target_cc() {
    export CC="cc -arch $ARCH" CXX="c++ -arch $ARCH" OBJC="cc -arch $ARCH"
    export CFLAGS="-O2" LDFLAGS="-arch $ARCH"
}

write_meson_cross() {
    local f="$BUILD/$ARCH/meson-cross.ini" family=x86_64
    [ "$ARCH" = arm64 ] && family=aarch64
    cat > "$f" <<EOF
[binaries]
c = ['cc', '-arch', '$ARCH']
cpp = ['c++', '-arch', '$ARCH']
objc = ['cc', '-arch', '$ARCH']
ar = 'ar'
strip = 'strip'
pkg-config = '$TOOLS/bin/pkgconf'

[host_machine]
system = 'darwin'
subsystem = 'macos'
kernel = 'xnu'
cpu_family = '$family'
cpu = '$ARCH'
endian = 'little'
EOF
    MESON_CROSS="--cross-file $f"
}

# Запустить команду с выводом в лог; при ошибке показать конец лога.
run() {
    local name="$1"; shift
    local log="$LOGS/$name.log"
    if ! "$@" >>"$log" 2>&1; then
        echo "Ошибка на шаге «${name}». Последние строки $log:" >&2
        tail -40 "$log" >&2
        exit 1
    fi
}

check_tools() {
    step "Проверяю инструменты"
    [ "$(uname -s)" = "Darwin" ] || { echo "Скрипт рассчитан на macOS." >&2; exit 1; }
    if ! xcode-select -p >/dev/null 2>&1; then
        echo "Нет Xcode Command Line Tools. Установите: xcode-select --install" >&2
        exit 1
    fi
    local t
    for t in cc make curl tar xz shasum python3 patch; do
        # xz отдельно не нужен: системный tar (bsdtar) сам распаковывает .xz
        [ "$t" = xz ] && continue
        command -v "$t" >/dev/null || { echo "Не найдено: $t" >&2; exit 1; }
    done
    echo "macOS $(sw_vers -productVersion), $ARCH, цель: macOS $MACOSX_DEPLOYMENT_TARGET+, задач: $JOBS"
}

# fetch <URL> <SHA256>: скачать в build/downloads (если ещё нет) и проверить сумму.
fetch() {
    local url="$1" sum="$2" file
    file="$DL/$(basename "$url")"
    if [ -f "$file" ] && echo "$sum  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
        echo "  есть: $(basename "$file")"
        return
    fi
    echo "  качаю: $url"
    curl -fL --retry 3 --progress-bar -o "$file.part" "$url"
    if ! echo "$sum  $file.part" | shasum -a 256 -c - >/dev/null 2>&1; then
        echo "Контрольная сумма не совпала: $(basename "$file")" >&2
        echo "  ожидалась: $sum" >&2
        echo "  получена:  $(shasum -a 256 "$file.part" | cut -d' ' -f1)" >&2
        rm -f "$file.part"
        exit 1
    fi
    mv "$file.part" "$file"
}

# unpack <архив>: распаковать заново в build/src.
unpack() {
    local file="$DL/$(basename "$1")" dir
    dir="$SRC/$(basename "$file" | sed -E 's/\.tar\.(xz|bz2|gz)$//')"
    rm -rf "$dir"
    tar -xf "$file" -C "$SRC"
    echo "$dir"
}

download_all() {
    step "Скачиваю и проверяю исходники"
    fetch "$PKGCONF_URL" "$PKGCONF_SHA256"
    fetch "$SLANG_URL" "$SLANG_SHA256"
    fetch "$GLIB_URL" "$GLIB_SHA256"
    fetch "$GETTEXT_URL" "$GETTEXT_SHA256"
    fetch "$OPENSSL_URL" "$OPENSSL_SHA256"
    fetch "$LIBSSH2_URL" "$LIBSSH2_SHA256"
    fetch "$MC_URL" "$MC_SHA256"
}

setup_python() {
    step "Ставлю meson $MESON_VERSION и ninja $NINJA_VERSION во временное окружение"
    # Каталог логов архитектуры ещё не задан: лог этого шага кладём в build/logs.
    local LOGS="$BUILD/logs"
    mkdir -p "$LOGS"
    if [ ! -x "$VENV/bin/meson" ] || [ "$("$VENV/bin/meson" --version)" != "$MESON_VERSION" ]; then
        rm -rf "$VENV"
        run python-venv python3 -m venv "$VENV"
        run python-venv "$VENV/bin/pip" install --disable-pip-version-check -q \
            "meson==$MESON_VERSION" "ninja==$NINJA_VERSION"
    fi
}

build_pkgconf() {
    step "pkgconf $PKGCONF_VERSION (инструмент сборки)"
    if [ -x "$TOOLS/bin/pkgconf" ]; then echo "  уже собран"; return; fi
    local d; d="$(unpack "$PKGCONF_URL")"
    cd "$d"
    run pkgconf env -u CC -u CXX -u OBJC -u LDFLAGS ./configure --prefix="$TOOLS" --disable-shared --enable-static \
        --with-system-libdir=/usr/lib --with-system-includedir=/usr/include
    run pkgconf make -j"$JOBS"
    run pkgconf make install
    ln -sf pkgconf "$TOOLS/bin/pkg-config"
}

build_slang() {
    step "slang $SLANG_VERSION"
    local d; d="$(unpack "$SLANG_URL")"
    cd "$d"
    # shellcheck disable=SC2086
    run slang ./configure $HOST_ARGS --prefix="$DEPS" \
        --without-png --without-pcre --without-onig --without-z --without-iconv
    # Сборку slang нельзя распараллелить надёжно, поэтому без -j.
    run slang make static
    run slang make install-static
}

build_glib() {
    step "glib $GLIB_VERSION (pcre2, libffi, gvdb подтянет meson)"
    local d; d="$(unpack "$GLIB_URL")"
    cd "$d"
    # nls=disabled: переводы самого glib mc не нужны. glib тогда берёт свою заглушку
    # proxy-libintl. Она ставится как libintl.a и её затрёт настоящая libintl из gettext,
    # поэтому сохраняем заглушку под другим именем: её функции g_libintl_* нужны glib.
    # shellcheck disable=SC2086
    # CC/LDFLAGS с -arch убираем: meson берёт компилятор цели из cross-файла, а из этих
    # переменных собрал бы под чужую архитектуру и вспомогательные программы сборки.
    run glib env -u CC -u CXX -u OBJC -u CFLAGS -u LDFLAGS \
        meson setup _build $MESON_CROSS --prefix="$DEPS" --buildtype=release \
        -Ddefault_library=static -Dtests=false -Dintrospection=disabled -Dnls=disabled \
        -Dlibmount=disabled -Dselinux=disabled -Dxattr=false -Dman-pages=disabled \
        -Ddocumentation=false -Dsysprof=disabled \
        -Dc_args="-I$DEPS/include" -Dc_link_args="-L$DEPS/lib"
    run glib ninja -C _build -j "$JOBS"
    run glib ninja -C _build install
    local proxy
    proxy="$(find _build/subprojects -name libintl.a | head -1)"
    [ -n "$proxy" ] || { echo "Не найдена proxy-libintl после сборки glib" >&2; exit 1; }
    cp "$proxy" "$DEPS/lib/libgproxyintl.a"
}

build_gettext() {
    step "libintl из gettext $GETTEXT_VERSION (переводы интерфейса mc)"
    local d; d="$(unpack "$GETTEXT_URL")"
    cd "$d/gettext-runtime"
    # shellcheck disable=SC2086
    run gettext ./configure $HOST_ARGS --prefix="$DEPS" --disable-shared --enable-static \
        --disable-java --disable-csharp --disable-libasprintf --with-included-gettext
    run gettext make -j"$JOBS"
    run gettext make install
}

build_openssl() {
    step "OpenSSL $OPENSSL_VERSION (криптография для SFTP)"
    local d; d="$(unpack "$OPENSSL_URL")"
    cd "$d"
    # Архитектуру задаёт цель darwin64-<arch>-cc (сама добавляет -arch), поэтому CC и
    # флаги цели убираем. Нужны только libcrypto и libssl: build_libs и install_dev
    # не собирают программу openssl, тесты и документацию.
    run openssl env -u CC -u CFLAGS -u LDFLAGS perl ./Configure "darwin64-$ARCH-cc" \
        --prefix="$DEPS" --libdir=lib no-shared no-module no-tests no-docs
    run openssl make -j"$JOBS" build_libs
    run openssl make install_dev
}

build_libssh2() {
    step "libssh2 $LIBSSH2_VERSION (SFTP)"
    local d; d="$(unpack "$LIBSSH2_URL")"
    cd "$d"
    # Без zlib: сжатие SSH для SFTP не нужно, а zlib.pc на macOS нет, и pkg-config не
    # нашёл бы libssh2.
    # shellcheck disable=SC2086
    run libssh2 ./configure $HOST_ARGS --prefix="$DEPS" --disable-shared --enable-static \
        --with-crypto=openssl --with-libssl-prefix="$DEPS" --without-libz --disable-examples-build \
        --disable-docker-tests --disable-sshd-tests
    run libssh2 make -j"$JOBS" -C src
    run libssh2 make -C src install
    run libssh2 make install-pkgconfigDATA install-includeHEADERS
}

build_mc() {
    step "Midnight Commander $MC_VERSION"
    local d; d="$(unpack "$MC_URL")"
    cd "$d"
    local cppflags="-I$DEPS/include" prefix
    if [ "$APPLY_PATCH" = 1 ]; then
        local p
        for p in "$ROOT"/patches/mc-"$MC_VERSION"-*.patch; do
            echo "  накладываю patches/$(basename "$p")"
            run mc-patch patch -p1 -i "$p"
        done
    fi
    if [ -n "$PREFIX" ]; then
        prefix="$PREFIX"
    else
        prefix="$PLACEHOLDER"
        cppflags="$cppflags -DMC_RELOC_PREFIX=\\\"$PLACEHOLDER\\\""
    fi
    # LIBS: заглушка g_libintl_* для glib, а iconv и CoreFoundation нужны статической libintl.
    # shellcheck disable=SC2086
    run mc ./configure $HOST_ARGS --prefix="$prefix" \
        --with-screen=slang --enable-vfs --enable-vfs-sftp \
        --without-x --without-gpm-mouse --disable-shared --enable-static \
        --with-libintl-prefix="$DEPS" \
        CPPFLAGS="$cppflags" LDFLAGS="-arch $ARCH -L$DEPS/lib" \
        LIBS="-lgproxyintl -liconv -framework CoreFoundation" \
        CFLAGS="-O2" PKG_CONFIG="$TOOLS/bin/pkgconf --static"
    grep -q '^#define ENABLE_VFS_SFTP 1' config.h || { echo "SFTP не включился в mc (см. $LOGS/mc.log)" >&2; exit 1; }
    grep -q '^USE_NLS = yes' Makefile || echo "  внимание: переводы (NLS) не включились, mc будет на английском"
    run mc make -j"$JOBS"
    if [ -n "$PREFIX" ]; then
        run mc make install
    else
        rm -rf "$STAGE"
        run mc make install DESTDIR="$STAGE"
    fi
    # Линкер сам подписывает только arm64; x86_64 после кросс-сборки подписываем ad-hoc,
    # чтобы у обеих половин универсального бинарника была подпись.
    codesign -s - -f "${PREFIX:-$STAGE$PLACEHOLDER}/bin/mc" 2>/dev/null
}

# Скопировать лицензии всего, что вшито в бинарник.
copy_licenses() {
    local out="$1/share/doc/mc-macos/licenses" f
    mkdir -p "$out"
    cp "$SRC/mc-$MC_VERSION/COPYING" "$out/mc-COPYING"
    cp "$SRC/slang-$SLANG_VERSION/COPYING" "$out/slang-COPYING"
    cp "$SRC/glib-$GLIB_VERSION/COPYING" "$out/glib-COPYING"
    cp "$SRC/gettext-$GETTEXT_VERSION/gettext-runtime/intl/COPYING.LIB" "$out/libintl-COPYING.LIB" 2>/dev/null ||
        cp "$SRC/gettext-$GETTEXT_VERSION/COPYING" "$out/gettext-COPYING"
    cp "$SRC/openssl-$OPENSSL_VERSION/LICENSE.txt" "$out/openssl-LICENSE.txt"
    cp "$SRC/libssh2-$LIBSSH2_VERSION/COPYING" "$out/libssh2-COPYING"
    for f in "$SRC/glib-$GLIB_VERSION"/subprojects/pcre2-*/LICENCE* "$SRC/glib-$GLIB_VERSION"/subprojects/libffi*/LICENSE*; do
        [ -f "$f" ] && cp "$f" "$out/$(basename "$(dirname "$f")" | sed 's/-[0-9].*//')-$(basename "$f")"
    done
    cat > "$out/README.txt" <<EOF
mc собран статически с этими библиотеками; их лицензии лежат рядом:
  mc $MC_VERSION (GPL-3.0+), slang $SLANG_VERSION (GPL-2.0+), glib $GLIB_VERSION (LGPL-2.1+),
  libintl из gettext $GETTEXT_VERSION (LGPL-2.1+), pcre2 (BSD), libffi (MIT),
  libssh2 $LIBSSH2_VERSION (BSD-3-Clause), OpenSSL $OPENSSL_VERSION (Apache-2.0).
Исходники и скрипт сборки, позволяющий пересобрать mc с изменёнными библиотеками,
опубликованы вместе с этим пакетом (build.sh, versions.sh, patches/).
EOF
}

package() {
    local name="mc-$MC_VERSION-macos-$ARCH" pkg arch_label="$ARCH"
    case "$ARCH" in
        universal) arch_label="arm64 + x86_64 (любой Mac: Apple Silicon и Intel)" ;;
        arm64)     arch_label="arm64 (только Mac на Apple Silicon: M1 и новее)" ;;
        x86_64)    arch_label="x86_64 (только Mac на Intel)" ;;
    esac
    pkg="$DIST/$name"
    step "Упаковываю $name.tar.gz"
    rm -rf "$pkg" "$pkg.tar.gz"
    mkdir -p "$pkg"
    cp -R "$STAGE$PLACEHOLDER/" "$pkg/"
    copy_licenses "$pkg"
    cp "$ROOT/packaging/install.sh" "$ROOT/packaging/uninstall.sh" "$pkg/"
    chmod +x "$pkg/install.sh" "$pkg/uninstall.sh"
    sed -e "s|@MC_VERSION@|$MC_VERSION|g" -e "s|@ARCH@|$arch_label|g" \
        -e "s|@MACOS_MIN@|$MACOSX_DEPLOYMENT_TARGET|g" -e "s|@PKG_NAME@|$name|g" \
        "$ROOT/packaging/README.txt" > "$pkg/README.txt"
    xattr -cr "$pkg" 2>/dev/null || true
    (cd "$DIST" && COPYFILE_DISABLE=1 tar -czf "$name.tar.gz" "$name")
    (cd "$DIST" && shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256")
    echo
    echo "Готово: $DIST/$name.tar.gz ($(du -h "$DIST/$name.tar.gz" | cut -f1))"
    echo "SHA256: $(cut -d' ' -f1 "$DIST/$name.tar.gz.sha256")"
    echo "Установка: tar xzf $name.tar.gz && cd $name && ./install.sh"
}


# check_binary <путь> <архитектуры через пробел>
check_binary() {
    local bin="$1" want="$2" got
    step "Проверяю бинарник"
    got="$(lipo -archs "$bin")"
    [ "$got" = "$want" ] || { echo "Архитектуры бинарника: «${got}», ожидались «${want}»" >&2; exit 1; }
    # Кроме системных библиотек macOS бинарник ни от чего зависеть не должен.
    # Строки без отступа — заголовки (у универсального файла по одному на архитектуру).
    if otool -L "$bin" | grep -E '^[[:space:]]' | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)'; then
        echo "Бинарник ссылается на несистемные библиотеки (см. выше)." >&2
        exit 1
    fi
    codesign -v "$bin" || { echo "Подпись бинарника недействительна" >&2; exit 1; }
    echo "  архитектуры: $got, зависимости только системные, подпись в порядке"
    case " $got " in
        *" $NATIVE_ARCH "*) TERM="${TERM:-xterm-256color}" "$bin" --version | head -1 | sed 's/^/  /' ;;
        *) echo "  запуск пропущен: этот Mac не умеет выполнять $got без Rosetta" ;;
    esac
}

# Собрать зависимости и mc под $ARCH.
build_one() {
    set_arch_dirs
    rm -rf "$DEPS" "$LOGS"
    mkdir -p "$SRC" "$DEPS" "$LOGS"
    export PKG_CONFIG_PATH="$DEPS/lib/pkgconfig"
    # Только наши .pc-файлы: чужие (например, от Homebrew) не должны попасть в сборку.
    export PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig"
    unset CC CXX OBJC LDFLAGS
    printf '\n######## Архитектура: %s%s ########\n' "$ARCH" \
        "$([ "$ARCH" != "$NATIVE_ARCH" ] && echo ' (кросс-компиляция)')"
    build_pkgconf
    use_target_cc
    [ "$ARCH" != "$NATIVE_ARCH" ] && write_meson_cross
    build_slang
    build_glib
    build_gettext
    build_openssl
    build_libssh2
    build_mc
}

# Склеить arm64 и x86_64 в один пакет: отличается только bin/mc, остальное — скрипты и данные.
make_universal() {
    local a="$BUILD/arm64/stage$PLACEHOLDER" x="$BUILD/x86_64/stage$PLACEHOLDER"
    step "Склеиваю arm64 и x86_64 в универсальный бинарник"
    local d
    for d in etc libexec share; do
        if ! diff -r "$a/$d" "$x/$d" >/dev/null; then
            echo "Файлы сборок arm64 и x86_64 различаются не только бинарником:" >&2
            diff -rq "$a/$d" "$x/$d" >&2 || true
            exit 1
        fi
    done
    STAGE="$BUILD/universal/stage"
    rm -rf "$STAGE" && mkdir -p "$STAGE$PLACEHOLDER"
    cp -R "$a/" "$STAGE$PLACEHOLDER/"
    lipo -create "$a/bin/mc" "$x/bin/mc" -output "$STAGE$PLACEHOLDER/bin/mc"
    # Перестраховка: у arm64 подпись обязательна, переподписываем ad-hoc весь файл.
    codesign -s - -f "$STAGE$PLACEHOLDER/bin/mc" 2>/dev/null
}

main() {
    check_tools
    mkdir -p "$DL"
    export PATH="$TOOLS/bin:$VENV/bin:$PATH"

    download_all
    setup_python

    if [ "$UNIVERSAL" = 1 ]; then
        for ARCH in arm64 x86_64; do
            build_one
            check_binary "$STAGE$PLACEHOLDER/bin/mc" "$ARCH"
            # Заодно отдельный архив под эту архитектуру: он вдвое меньше универсального.
            package
        done
        make_universal
        check_binary "$STAGE$PLACEHOLDER/bin/mc" "x86_64 arm64"
        ARCH=universal
        package
    else
        build_one
        if [ -n "$PREFIX" ]; then
            check_binary "$PREFIX/bin/mc" "$ARCH"
            echo
            echo "mc установлен в $PREFIX. Добавьте в PATH: export PATH=\"$PREFIX/bin:\$PATH\""
        else
            check_binary "$STAGE$PLACEHOLDER/bin/mc" "$ARCH"
            package
        fi
    fi
}

main
