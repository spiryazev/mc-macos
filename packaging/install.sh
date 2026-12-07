#!/bin/bash
# Установщик Midnight Commander для macOS (переносимая сборка из build.sh).
# Права администратора не нужны: всё ставится в домашний каталог.
#
#   ./install.sh                 — установить в ~/.local/opt/mc
#   ./install.sh /путь/к/папке   — установить в другую папку
#   MC_NO_PROFILE=1 ./install.sh — не трогать ~/.bash_profile и ~/.zshrc
#
# Что делает:
#   1. копирует mc в папку установки и прописывает её путь в конфиги и скрипты;
#   2. создаёт ссылки mc, mcedit, mcview, mcdiff в ~/.local/bin;
#   3. добавляет в ~/.bash_profile и ~/.zshrc (если есть) ~/.local/bin в PATH
#      и алиас mc, чтобы после выхода из mc оставаться в его текущем каталоге.

set -euo pipefail

PLACEHOLDER="/opt/__mc_reloc_prefix__"
SRC="$(cd "$(dirname "$0")" && pwd)"
DEST="${1:-$HOME/.local/opt/mc}"
BINDIR="$HOME/.local/bin"
MARK_BEGIN="# >>> mc (Midnight Commander) >>>"
MARK_END="# <<< mc (Midnight Commander) <<<"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Эта сборка только для macOS." >&2
    exit 1
fi
# Архитектура бинарника (arm64 или x86_64) должна совпадать с этим Mac.
# На Apple Silicon x86_64-сборка запустится через Rosetta 2, поэтому её не блокируем.
# file есть в любой macOS (lipo без Xcode открывает окно установки инструментов).
PKG_ARCH="$(file -b "$SRC/bin/mc" | grep -oE "arm64|x86_64" | sort -u | tr "\n" " ")"
[ -n "$PKG_ARCH" ] || PKG_ARCH=unknown
case " $PKG_ARCH " in
    *" $(uname -m) "*|*" x86_64 "*|*" unknown "*) ;;
    *) echo "Эта сборка для $PKG_ARCH, а этот Mac — $(uname -m)." >&2; exit 1 ;;
esac

case "$DEST" in
    /*) ;;
    *) DEST="$(pwd)/$DEST" ;;
esac
case "$DEST" in
    *[[:space:]]*) echo "Путь установки не должен содержать пробелов: $DEST" >&2; exit 1 ;;
esac

echo "Устанавливаю mc в $DEST"
if [ -d "$DEST" ]; then
    rm -rf "$DEST.old"
    mv "$DEST" "$DEST.old"
    echo "  прежняя установка перенесена в $DEST.old"
fi
mkdir -p "$DEST"
cp -R "$SRC/bin" "$SRC/etc" "$SRC/libexec" "$SRC/share" "$DEST/"

# Прописать фактический путь установки во все текстовые файлы (конфиги, скрипты, справка).
grep -rlI "$PLACEHOLDER" "$DEST" | while IFS= read -r f; do
    LC_ALL=C sed -i '' "s|$PLACEHOLDER|$DEST|g" "$f"
done

# Снять карантин, если архив скачан браузером, иначе macOS может не дать запустить бинарник.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

mkdir -p "$BINDIR"
for b in mc mcedit mcview mcdiff; do
    if [ -e "$DEST/bin/$b" ]; then
        ln -sf "$DEST/bin/$b" "$BINDIR/$b"
    fi
done
echo "  ссылки созданы в $BINDIR"

add_profile_block() {
    local file="$1"
    [ -f "$file" ] || return 0
    # Убрать старый блок, если установщик уже запускался.
    if grep -qF "$MARK_BEGIN" "$file"; then
        LC_ALL=C sed -i '' "/$MARK_BEGIN/,/$MARK_END/d" "$file"
    fi
    cat >> "$file" <<EOF
$MARK_BEGIN
case ":\$PATH:" in *":\$HOME/.local/bin:"*) ;; *) export PATH="\$HOME/.local/bin:\$PATH" ;; esac
alias mc='. $DEST/libexec/mc/mc-wrapper.sh'
$MARK_END
EOF
    echo "  алиас и PATH добавлены в $file"
}

# bashrc только для встроенной оболочки mc (Ctrl+O). Если файл ~/.local/share/mc/bashrc есть,
# mc читает его вместо ~/.bashrc; без него bash в mc показывает голый prompt "bash-3.2$".
# Личный ~/.bashrc не меняется, а подключается из этого файла. Файл, созданный не нами
# (без метки mc-bashrc), не перезаписываем.
MC_BASHRC="$HOME/.local/share/mc/bashrc"
if [ ! -e "$MC_BASHRC" ] || grep -q '^# mc-bashrc:' "$MC_BASHRC"; then
    mkdir -p "$(dirname "$MC_BASHRC")"
    cat > "$MC_BASHRC" <<'EOF'
# mc-bashrc: создан установщиком mc. Читается ТОЛЬКО встроенной оболочкой mc (Ctrl+O):
# если этот файл есть, mc загружает его вместо ~/.bashrc.
# Системные настройки macOS: prompt вида "хост:каталог пользователь$" и интеграция с Terminal.app.
[ -r /etc/bashrc ] && . /etc/bashrc
# Личный ~/.bashrc, если он есть, тоже подключаем, чтобы в mc работали ваши настройки.
[ -r "$HOME/.bashrc" ] && . "$HOME/.bashrc"
EOF
    echo "  оболочка mc настроена: $MC_BASHRC"
else
    echo "  $MC_BASHRC уже есть и создан не установщиком — оставляю как есть"
fi

if [ "${MC_NO_PROFILE:-0}" != "1" ]; then
    # Для bash профиль создаём, если его нет; zsh трогаем, только если он уже настроен.
    [ -f "$HOME/.bash_profile" ] || touch "$HOME/.bash_profile"
    add_profile_block "$HOME/.bash_profile"
    add_profile_block "$HOME/.zshrc"
fi

# mc требует TERM даже для --version; при запуске не из терминала подставляем значение.
if TERM="${TERM:-xterm-256color}" "$DEST/bin/mc" --version >/dev/null 2>&1; then
    echo "Готово: $(TERM="${TERM:-xterm-256color}" "$DEST/bin/mc" --version | head -1)"
    echo "Откройте новое окно терминала (или выполните: source ~/.bash_profile) и наберите mc."
else
    echo "Внимание: mc не запустился, проверьте $DEST/bin/mc" >&2
    exit 1
fi
