#!/bin/bash
# Удаление Midnight Commander, установленного через install.sh.
#   ./uninstall.sh [папка установки]   (по умолчанию ~/.local/opt/mc)
# Личные настройки mc (~/.config/mc, ~/.local/share/mc) не трогаются,
# кроме ~/.local/share/mc/bashrc, если его создал install.sh.

set -euo pipefail

DEST="${1:-$HOME/.local/opt/mc}"
BINDIR="$HOME/.local/bin"
MARK_BEGIN="# >>> mc (Midnight Commander) >>>"
MARK_END="# <<< mc (Midnight Commander) <<<"

for b in mc mcedit mcview mcdiff; do
    # Удаляем только наши ссылки, чужие файлы с такими именами не трогаем.
    if [ -L "$BINDIR/$b" ] && [ "$(readlink "$BINDIR/$b")" = "$DEST/bin/$b" ]; then
        rm -f "$BINDIR/$b"
    fi
done

for f in "$HOME/.bash_profile" "$HOME/.zshrc"; do
    if [ -f "$f" ] && grep -qF "$MARK_BEGIN" "$f"; then
        LC_ALL=C sed -i '' "/$MARK_BEGIN/,/$MARK_END/d" "$f"
        echo "Блок mc убран из $f"
    fi
done

# bashrc оболочки mc удаляем, только если его создал установщик (есть метка).
MC_BASHRC="$HOME/.local/share/mc/bashrc"
if [ -f "$MC_BASHRC" ] && grep -q '^# mc-bashrc:' "$MC_BASHRC"; then
    rm -f "$MC_BASHRC"
    echo "Удалено: $MC_BASHRC"
fi

if [ -x "$DEST/bin/mc" ]; then
    rm -rf "$DEST" "$DEST.old"
    echo "Удалено: $DEST"
fi
echo "Готово. Откройте новое окно терминала, чтобы алиас mc пропал."
