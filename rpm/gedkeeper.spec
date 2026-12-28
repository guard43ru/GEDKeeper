# Пакует уже собранную self-contained Release-сборку GEDKeeper (dotnet build ... Platform=Linux
# или Linux_ARM), сам ничего не компилирует. Один RPM ставится на EL 9/10 и Fedora.
# Запуск из каталога исходников (обычно через .github/scripts/package-rpm.sh):
#   rpmbuild -bb --build-in-place --target x86_64|aarch64 --define 'gk_version 3.16.0' \
#     --define 'gk_opencv /путь/libOpenCvSharpExtern.so' gedkeeper.spec
%{!?gk_version:%{error:нужен --define 'gk_version X.Y.Z'}}
%{!?gk_opencv:%{error:нужен --define 'gk_opencv /путь/libOpenCvSharpExtern.so'}}

# Внутри готовые бинарники .NET и NuGet: отладочных данных нет, а strip и прочая
# обработка brp-* могут их испортить (и не умеют чужую архитектуру при --target).
%global debug_package %{nil}
%global __os_install_post %{nil}
# Ссылки /usr/lib/.build-id конфликтовали бы с другими пакетами с тем же рантаймом .NET.
%global _build_id_links none

Name:           gedkeeper
Version:        %{gk_version}
# Без %%{?dist}: пакет общий для всех дистрибутивов.
Release:        1
Summary:        Personal genealogical database editor
License:        GPL-3.0-only
URL:            https://github.com/Serg-Norseman/GEDKeeper
ExclusiveArch:  x86_64 aarch64

# Автопоиск выключен: он объявил бы встроенные libcoreclr.so и др. доступными
# всей системе и потребовал бы необязательную liblttng-ust.so.0, которой нет в новых дистрибутивах.
AutoReqProv:    no
# Интерфейс (GtkSharp); приносит cairo, pango, gdk-pixbuf, fontconfig, X11, GL.
Requires:       gtk3
# Фото программа рисует через BMP, а в EL 10 его чтение вынесено из gdk-pixbuf2 2.42.12 в этот
# пакет (EPEL). В EL 9 (2.42.6) и новых Fedora (2.44, glycin) BMP читается и так.
Requires:       (gdk-pixbuf2-modules-extra if (gdk-pixbuf2 >= 2.42.12 with gdk-pixbuf2 < 2.43))
# .NET загружает эти две через dlopen: без ICU приложение не стартует, без OpenSSL нет HTTPS.
Requires:       libicu
# OpenSSL именно третий и по имени библиотеки: в Fedora 45 основной уже 4, его .NET 8 не знает.
Requires:       libssl.so.3()(64bit)
Requires:       libcrypto.so.3()(64bit)
# Вместо встроенной libe_sqlite3.so, см. %%install.
Requires:       libsqlite3.so.0()(64bit)
# Уведомления на рабочем столе, dlopen: без неё приложение пишет ошибку при старте.
Requires:       libnotify
# Прямые зависимости (NEEDED) рантайма .NET.
Requires:       glibc
Requires:       libgcc
Requires:       libstdc++
# По имени библиотеки: в Fedora её даёт zlib-ng-compat, в EL - zlib.
Requires:       libz.so.1()(64bit)

%description
GEDKeeper is a program for working with a personal genealogical database:
GEDCOM files, family trees, charts, statistics and reports.
The .NET runtime is bundled.

%install
app=%{buildroot}%{_libdir}/%{name}
mkdir -p $app/plugins %{buildroot}%{_bindir}
cp -r bin locales samples scripts themes externals backgrounds $app/
# runtimes - библиотеки всех платформ (~0,5 ГБ); приложение их отсюда не загружает, нужные
# лежат в bin. x64 и x86 - библиотеки Tesseract для Windows.
find plugins -mindepth 1 -maxdepth 1 ! -name runtimes ! -name x64 ! -name x86 \
    -exec cp -r -t $app/plugins/ {} +
# Распознавание лиц (GKVisionPlugin): нативной библиотеки для Linux в сборке апстрима нет,
# собираем сами (build-opencv.sh). Модель плагин распаковал бы в свой каталог при первом
# вызове, но у пользователя нет прав на запись туда, поэтому кладём её готовой.
install -m755 %{gk_opencv} $app/bin/libOpenCvSharpExtern.so
gzip -dc projects/plugins/GKVisionPlugin/Resources/haarcascade.gz > $app/plugins/haarcascade_frontalface_default.xml

# Обход: GTK сам загружает системную SQLite, и вызовы встроенной копии между её же функциями
# уходят в системную. Встроенная остаётся без инициализации, программа падает при открытии места
# (кэш карты). Поэтому копия в процессе должна быть одна - системная.
ln -sf ../../libsqlite3.so.0 $app/bin/libe_sqlite3.so

find $app -type d -exec chmod 755 {} +
find $app -type f -exec chmod 644 {} +
chmod 755 $app/bin/GEDKeeper3
ln -s ../%{_lib}/%{name}/bin/GEDKeeper3 %{buildroot}%{_bindir}/%{name}

install -Dpm644 deploy/gedkeeper.appdata.xml %{buildroot}%{_datadir}/metainfo/%{name}.appdata.xml
install -Dpm644 deploy/application-x-gedkeeper.xml %{buildroot}%{_datadir}/mime/packages/%{name}.xml
install -Dpm644 deploy/rpm/gedkeeper.desktop %{buildroot}%{_datadir}/applications/%{name}.desktop
install -Dpm644 deploy/gedkeeper.png %{buildroot}%{_datadir}/pixmaps/%{name}.png

%files
%license LICENSE
%{_bindir}/%{name}
%{_libdir}/%{name}
%{_datadir}/metainfo/%{name}.appdata.xml
%{_datadir}/mime/packages/%{name}.xml
%{_datadir}/applications/%{name}.desktop
%{_datadir}/pixmaps/%{name}.png
