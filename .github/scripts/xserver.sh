#!/bin/bash
# X-сервер и наблюдатель ВНЕ проверяемого контейнера (раннер CI или соседний контейнер):
# так инструменты проверки не могут притащить недостающие зависимости.
#   xserver.sh <номер дисплея> <общий каталог>
# Нужны Xvfb, xwininfo, xdotool, ImageMagick (import). Сокет: /tmp/.X11-unix/X<номер>.
N=$1; DIR=$2; export DISPLAY=:$N
Xvfb ":$N" -screen 0 1280x900x24 -ac -nolisten tcp -extension MIT-SHM > "$DIR/xvfb.log" 2>&1 &
trap 'kill %1' EXIT
while kill -0 %1 2>/dev/null; do
    if xwininfo -root -tree > "$DIR/tree.tmp" 2>/dev/null; then
        # В дереве есть и скрытые окна: оставляем только показанные на экране.
        grep -E '^ +0x[0-9a-f]+ ' "$DIR/tree.tmp" | while read -r id rest; do
            xwininfo -id "$id" 2>/dev/null | grep -q 'Map State: IsViewable' && echo "$id $rest"
        done > "$DIR/w.tmp"
        mv "$DIR/w.tmp" "$DIR/windows.txt"
        [ -e "$DIR/shoot" ] && import -window root "$DIR/screen.png" && rm -f "$DIR/shoot"
    fi
    if [ -e "$DIR/open-place" ]; then
        # Вкладка "Места" последняя, её положение зависит от шрифтов: идём справа налево,
        # пока щелчок не сменит картинку. Снимок place.png есть, только если карточка открылась.
        for x in 1130 1110 1090 1070 1050 1030 1010; do
            old=$(import -window root rgb:- | md5sum)
            xdotool mousemove "$x" 207 click 1; sleep 1
            [ "$(import -window root rgb:- | md5sum)" != "$old" ] || continue
            xdotool mousemove 300 264 click --repeat 2 --delay 80 1; sleep 5
            break
        done
        import -window root "$DIR/after-click.png"
        LC_ALL=C.UTF-8 xdotool search --name 'Местоположение' > /dev/null 2>&1 && cp "$DIR/after-click.png" "$DIR/place.png"
        rm -f "$DIR/open-place"
    fi
    sleep 1
done
