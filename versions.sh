# Версии исходников, ссылки и контрольные суммы SHA256.
# build.sh проверяет каждый скачанный архив по этой сумме и прерывается при несовпадении.
# Чтобы обновить пакет: поменяйте версию, ссылку и сумму (shasum -a 256 <архив>).
# Для mc и glib суммы сверены с официальными файлами .sha256 / .sha256sum на их сайтах.

MC_VERSION=4.8.33
MC_URL="https://ftp.osuosl.org/pub/midnightcommander/mc-${MC_VERSION}.tar.xz"
MC_SHA256=cae149d42f844e5185d8c81d7db3913a8fa214c65f852200a9d896b468af164c

GLIB_VERSION=2.90.1
GLIB_URL="https://download.gnome.org/sources/glib/2.90/glib-${GLIB_VERSION}.tar.xz"
GLIB_SHA256=93c941aa17d5eb1d53fe838365f29a8b4e539c222a256d974ec8f30fc413e396

SLANG_VERSION=2.3.3
SLANG_URL="https://www.jedsoft.org/releases/slang/slang-${SLANG_VERSION}.tar.bz2"
SLANG_SHA256=f9145054ae131973c61208ea82486d5dd10e3c5cdad23b7c4a0617743c8f5a18

GETTEXT_VERSION=1.0
GETTEXT_URL="https://ftp.gnu.org/gnu/gettext/gettext-${GETTEXT_VERSION}.tar.xz"
GETTEXT_SHA256=71132a3fb71e68245b8f2ac4e9e97137d3e5c02f415636eb508ae607bc01add7

# Для SFTP: libssh2 и криптография для неё из OpenSSL (ветка 3.5 — LTS, поддержка до 2030).
# Сумма OpenSSL сверена с официальным .sha256 на openssl.org; libssh2 с libssh2.org и с
# GitHub-релиза проекта совпадает байт в байт.
OPENSSL_VERSION=3.5.10
OPENSSL_URL="https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz"
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03

LIBSSH2_VERSION=1.11.1
LIBSSH2_URL="https://libssh2.org/download/libssh2-${LIBSSH2_VERSION}.tar.xz"
LIBSSH2_SHA256=9954cb54c4f548198a7cbebad248bdc87dd64bd26185708a294b2b50771e3769

PKGCONF_VERSION=3.0.11
PKGCONF_URL="https://distfiles.ariadne.space/pkgconf/pkgconf-${PKGCONF_VERSION}.tar.xz"
PKGCONF_SHA256=d0cd841bc8e55b9da888106c00dc256d05b7d1d8e5a46f4be4eb4c5125bd2dc4

# Инструменты сборки glib ставятся через pip во временное окружение внутри build/.
# meson 1.11 — последняя ветка, которая работает с системным Python 3.9 из Xcode.
MESON_VERSION=1.11.2
NINJA_VERSION=1.13.0
