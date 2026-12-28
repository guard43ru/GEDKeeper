#!/bin/bash
# Проверка RPM в ЧИСТОМ контейнере дистрибутива (от root):
#   smoke-test.sh <файл.rpm> <общий каталог> [предыдущий.rpm]
# Необязательно: SECS - время работы.
# DISPLAY - внешний X-сервер (см. xserver.sh), /tmp/.X11-unix примонтирован снаружи.
# В контейнер не ставится ничего, кроме пакета с зависимостями (в EL 10 ещё подключается EPEL).
set -uo pipefail
RPM=$1; DIR=$2; OLD=${3:-}; SECS=${SECS:-20}; FAIL=0
ok()  { echo "OK   $*"; }
bad() { echo "FAIL $*"; FAIL=1; }
check() { local t=$1; shift; if "$@"; then ok "$t"; else bad "$t"; fi; }

. /etc/os-release; echo "=== $PRETTY_NAME $(uname -m)"
# В EL 10 пакету нужен EPEL (модуль BMP, см. spec), в остальных хватает штатных репозиториев.
case ${PLATFORM_ID:-} in
    platform:el10) dnf -y -q install epel-release > "$DIR/dnf.log" 2>&1 || bad 'подключение EPEL' ;;
esac
rpm -qa | sort > /tmp/before
# Слабые зависимости выключены: Requires должно хватать самих по себе.
dnf -y -q --setopt=install_weak_deps=False install "$RPM" >> "$DIR/dnf.log" 2>&1 \
    || { tail -20 "$DIR/dnf.log"; bad "dnf install"; exit 1; }
ok "dnf install (добавлено пакетов: $(rpm -qa | sort | comm -13 /tmp/before - | wc -l))"
check 'rpm -V' rpm -V gedkeeper
EXE=$(readlink -f /usr/bin/gedkeeper)
check "/usr/bin/gedkeeper -> $EXE" test -x "$EXE"

# Обязательные библиотеки (NEEDED) всего ELF-кода пакета. Исключение: трассировка LTTng,
# .NET загружает её провайдер, только если библиотека есть.
MISS=$(rpm -ql gedkeeper | grep -E '\.so$|/GEDKeeper3$' | while read -r f; do
    LD_LIBRARY_PATH=$(dirname "$f") ldd "$f" 2>&1 | grep -E 'not found' | sed "s#^#$(basename "$f"):#"; done | grep -v liblttng-ust || true)
check "ldd: ненайденных библиотек нет $MISS" test -z "$MISS"

useradd -m tester 2>/dev/null
rm -f "$DIR/windows.txt" "$DIR/screen.png" "$DIR/place.png"
cd /
# Язык (русский) задан заранее, иначе первым откроется диалог выбора языка, а не главное окно.
# ~/.config на рабочем столе есть всегда, у свежего useradd - нет.
CFG=/home/tester/.config/GEDKeeper3e
mkdir -p $CFG; printf '[Common]\nInterfaceLang=1049\n' > $CFG/GEDKeeper2.ini
BASE=/home/tester/samples/Taras_Shevchenko.ged # база из самого пакета, есть и персоны, и места
cp -r "$(dirname "$EXE")/../samples" /home/tester/samples
chown -R tester: /home/tester
# chroot вместо runuser/su: их нет в образах Fedora.
as_user() { chroot --userspec=tester:tester / "$@"; }
# shellcheck disable=SC2120 # с аргументом вызывается ниже, через bash -c
gk() {
    as_user env HOME=/home/tester USER=tester DISPLAY="$DISPLAY" LANG=C.UTF-8 ${APP_ENV:-} \
        /usr/bin/gedkeeper "$@" >> "$DIR/app.out" 2>&1
}
gk_pid() { grep -lx gedkeeper /proc/[0-9]*/comm 2>/dev/null | head -1 | cut -d/ -f3; }
: > "$DIR/app.out"
# Первый запуск: с окном подсказок, его значок - BMP (см. spec).
gk &
sleep "$SECS"
PID=$(gk_pid)
if [ -n "$PID" ]; then ok "жив через $SECS с (pid $PID)"; else bad "процесс умер"; fi
# xserver.sh пишет только видимые окна. Порог размера отсекает диалоги, в том числе с ошибкой.
WIN=$(awk '/"GEDKeeper3"/ && match($0, /[0-9]+x[0-9]+\+/) {split(substr($0, RSTART), s, /[x+]/); if (s[1] >= 800 && s[2] >= 500) print}' "$DIR/windows.txt" 2>/dev/null)
check "видимое главное окно: $(echo "$WIN" | sed 's/^ *//')" test -n "$WIN"
if [ -n "$PID" ]; then kill "$PID"; sleep 2; kill -9 "$PID" 2>/dev/null; fi
# Второй запуск: без подсказок и вопроса об обновлении (он перекрывает окно), с открытой базой.
# Обход: "gedkeeper файл.ged" зависает (проверено на v3.16.0), поэтому файл передаёт работающей
# программе ещё один её запуск.
printf '[Common]\nInterfaceLang=1049\nShowTips=0\nAutoCheckUpdates=0\n' > $CFG/GEDKeeper2.ini
gk &
sleep 10
PID=$(gk_pid)
export -f gk as_user; export DIR APP_ENV
check 'передача базы работающей программе' timeout 20 bash -c 'gk "$1"' _ "$BASE"
sleep 6
check 'база открыта (имя файла в заголовке окна)' grep -q "\"${BASE##*/}" "$DIR/windows.txt"
touch "$DIR/shoot"; for _ in 1 2 3 4 5 6 7 8 9 10; do [ -e "$DIR/shoot" ] || break; sleep 1; done
check 'снимок экрана' test -s "$DIR/screen.png"
# Карточка места: карта с кэшем в SQLite (см. spec). Щёлкает xserver.sh.
touch "$DIR/open-place"; for _ in {1..40}; do [ -e "$DIR/open-place" ] || break; sleep 1; done
sleep 2
check 'карточка места открыта' test -s "$DIR/place.png"
check 'программа жива после открытия места' test -n "$PID" -a -d "/proc/$PID"
if [ -n "$PID" ]; then
    # Кому принадлежат реально загруженные библиотеки.
    # Читаем от того же пользователя: root в контейнере без CAP_SYS_PTRACE прав не имеет.
    as_user cat "/proc/$PID/maps" | awk '$6 ~ /^\/.*\.so/ {print $6}' | sort -u > "$DIR/maps.txt"
    xargs rpm -qf --qf '%{NAME}\n' < "$DIR/maps.txt" 2>/dev/null | sort | uniq -c > "$DIR/maps-pkgs.txt"
    kill "$PID"; sleep 2; kill -9 "$PID" 2>/dev/null
fi
cat $CFG/*.log > "$DIR/app.log" 2>/dev/null
check 'лог приложения есть' test -s "$DIR/app.log"
ERR=$(grep -hiE 'DllNotFound|unable to load|cannot open shared|cannot load library|TypeInitialization|Unhandled|valid ICU|\bERROR\b|No usable version|UnauthorizedAccess' "$DIR/app.out" "$DIR/app.log")
check "нет ошибок загрузки/исключений $ERR" test -z "$ERR"
check 'rpm -V после запуска' rpm -V gedkeeper
if [ -f "$OLD" ]; then
    NEW=$(rpm -q gedkeeper)
    dnf -y -q remove gedkeeper >> "$DIR/dnf.log" 2>&1
    if dnf -y -q --setopt=install_weak_deps=False install "$OLD" >> "$DIR/dnf.log" 2>&1; then
        WAS=$(rpm -q gedkeeper)
        dnf -y -q --setopt=install_weak_deps=False install "$RPM" >> "$DIR/dnf.log" 2>&1
        check "обновление $WAS -> $(rpm -q gedkeeper)" test "$WAS $(rpm -q gedkeeper)" = "$WAS $NEW" -a "$WAS" != "$NEW"
        check 'rpm -V после обновления' rpm -V gedkeeper
    else
        bad 'установка предыдущего релиза'
    fi
else
    echo "ПРОПУСК обновление: предыдущего релиза нет"
fi
dnf -y -q remove gedkeeper >> "$DIR/dnf.log" 2>&1 || bad 'dnf remove'
LEFT=$(ls -d /usr/lib64/gedkeeper /usr/bin/gedkeeper /usr/share/*/gedkeeper* /usr/share/mime/packages/gedkeeper.xml 2>/dev/null)
check "удаление без остатков $LEFT" test -z "$LEFT"
[ $FAIL = 0 ] && echo "ИТОГ: УСПЕХ" || echo "ИТОГ: ОШИБКА"
exit $FAIL
