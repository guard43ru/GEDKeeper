#!/bin/bash
# RPM из готовой self-contained Release-сборки. Запускать в контейнере rockylinux:9
# (самая старая цель) с пакетами rpm-build, file, cpio:
#   package-rpm.sh <каталог исходников> <x86_64|aarch64> <версия> <каталог результата> <libOpenCvSharpExtern.so>
# Каталог исходников не изменяется. Библиотеку OpenCV готовит build-opencv.sh.
set -euo pipefail
die() { echo "ОШИБКА: $*" >&2; exit 1; }
[ $# = 5 ] || die "нужны аргументы: исходники arch версия результат libOpenCvSharpExtern.so"

SRC=$(cd "$1" && pwd); ARCH=$2; VERSION=${3#v}
mkdir -p "$4"; OUT=$(cd "$4" && pwd)
OPENCV=$(readlink -f "$5"); [ -s "$OPENCV" ] || die "нет библиотеки: $5"
SPEC=$(readlink -f "$(dirname "$0")/../../rpm/gedkeeper.spec")
[ -f "$SPEC" ] || die "нет spec: $SPEC"
[[ $VERSION =~ ^[0-9]+(\.[0-9]+)+$ ]] || die "неподходящая версия: $VERSION"
case $ARCH in
    x86_64)  MACHINE='x86-64' ;;
    aarch64) MACHINE='ARM aarch64' ;;
    *) die "неизвестная архитектура: $ARCH" ;;
esac

# Состав исходников и сборки, на который рассчитан spec.
for d in bin locales samples scripts themes externals backgrounds plugins; do
    [ -n "$(ls -A "$SRC/$d" 2>/dev/null)" ] || die "нет каталога или он пуст: $SRC/$d"
done
for f in LICENSE bin/GEDKeeper3 bin/GEDKeeper3.dll bin/libcoreclr.so bin/libe_sqlite3.so plugins/GKStdReports.dll \
    deploy/gedkeeper.appdata.xml deploy/application-x-gedkeeper.xml deploy/gedkeeper.png deploy/rpm/gedkeeper.desktop \
    plugins/GKVisionPlugin.dll projects/plugins/GKVisionPlugin/Resources/haarcascade.gz; do
    [ -s "$SRC/$f" ] || die "нет файла: $SRC/$f"
done
file "$SRC/bin/GEDKeeper3" | grep -q "$MACHINE" || die "bin/GEDKeeper3 собран не для $ARCH"

# Управляемая и нативная части OpenCvSharp должны быть одной версии.
OPENCV_VERSION=4.10.0.20241108
grep -q "Include=\"OpenCvSharp4\" Version=\"$OPENCV_VERSION\"" "$SRC/projects/plugins/GKVisionPlugin/GKVisionPlugin.net.csproj" \
    || die "апстрим сменил версию OpenCvSharp4 (ждали $OPENCV_VERSION): обновите build-opencv.sh"

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
cd "$SRC"
rpmbuild -bb --build-in-place --target "$ARCH" --define "gk_version $VERSION" --define "gk_opencv $OPENCV" \
    --define "_topdir $WORK/rpmbuild" --define "_rpmdir $WORK/rpms" \
    "$SPEC" > "$WORK/log" 2>&1 || { cat "$WORK/log"; die "rpmbuild"; }
grep -iE 'warning|error' "$WORK/log" || true

RPM=$WORK/rpms/$ARCH/gedkeeper-$VERSION-1.$ARCH.rpm
[ -f "$RPM" ] || die "rpmbuild не создал $(basename "$RPM")"
# Нативный код в пакете - только ELF нужной архитектуры (сборки .NET сюда не относятся).
mkdir "$WORK/x"; (cd "$WORK/x"; rpm2cpio "$RPM" | cpio -idm --quiet)
find "$WORK/x" -type f -print0 | xargs -0 file -N > "$WORK/types"
BAD=$(grep -E ': +(ELF|PE32|Mach-O)' "$WORK/types" | grep -v 'Mono/\.Net assembly' | grep -vE "ELF 64-bit LSB .*$MACHINE" || true)
[ -z "$BAD" ] || die "чужой нативный код в пакете:"$'\n'"$BAD"
echo "файлов ELF ($MACHINE): $(grep -cE ': +ELF' "$WORK/types")"
cp "$RPM" "$OUT/"
ls -l "$OUT/$(basename "$RPM")"
