#!/bin/bash
# libOpenCvSharpExtern.so для плагина распознавания лиц. Запускать в контейнере rockylinux:9:
#   build-opencv.sh <каталог результата>
# Почему сами: в дистрибутивах этой обёртки нет, а готовые пакеты NuGet собраны под Ubuntu и
# требуют её библиотек. OpenCV вкомпонован статически, от системы нужны только glibc и libstdc++.
set -euo pipefail
OUT=$(cd "$1" && pwd)
JOBS=${JOBS:-4} # без ограничения компиляторам не хватает памяти

# Версия обязана совпадать с OpenCvSharp4 в GKVisionPlugin (проверяет package-rpm.sh).
OPENCV=71d3237a093b60a27601c20e9ee6c3e52154e8b1      # 4.10.0
CONTRIB=1ed3dd2c53888e3289afdb22ec4e9ebbff3dba87     # 4.10.0
OPENCVSHARP=352c778e2034a05b42d0b472a7930aef47147b14 # 4.10.0.20241108: тега нет, коммит той же даты

dnf -y -q --enablerepo=crb install git cmake gcc-c++ ninja-build # ninja только в CRB
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fetch() { # <репозиторий> <коммит> <каталог>
    git init -q "$W/$3"
    git -C "$W/$3" fetch -q --depth 1 "https://github.com/$1" "$2"
    git -C "$W/$3" checkout -q FETCH_HEAD
}
build() { # <каталог> <цель>; тысячи строк лога показываем только при сбое
    ninja -C "$1" -j "$JOBS" "$2" >"$W/log" 2>&1 || { tail -n 60 "$W/log"; exit 1; }
}
fetch opencv/opencv "$OPENCV" opencv
fetch opencv/opencv_contrib "$CONTRIB" contrib
fetch shimat/opencvsharp "$OPENCVSHARP" sharp

# Модули, на которые ссылается обёртка; видео, GUI и ускорители не нужны.
MODULES=core,imgproc,imgcodecs,videoio,highgui,video,calib3d,features2d,flann,objdetect,dnn,ml
MODULES+=,photo,stitching,aruco,bgsegm,dnn_superres,face,img_hash,line_descriptor,optflow,quality
MODULES+=,shape,superres,text,tracking,wechat_qrcode,xfeatures2d,ximgproc,xphoto,plot,datasets,videostab
FLAGS=()
for f in FFMPEG GSTREAMER GTK QT V4L 1394 OPENEXR TESSERACT OPENCL IPP ITT EIGEN LAPACK VTK ADE; do
    FLAGS+=("-DWITH_$f=OFF")
done
for f in TESTS PERF_TESTS EXAMPLES opencv_apps JAVA opencv_python3 SHARED_LIBS; do FLAGS+=("-DBUILD_$f=OFF"); done
for f in ZLIB PNG JPEG TIFF WEBP OPENJPEG; do FLAGS+=("-DBUILD_$f=ON"); done

cmake -S "$W/opencv" -B "$W/b-opencv" -GNinja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DENABLE_PIC=ON -DOPENCV_ENABLE_NONFREE=OFF \
    -DOPENCV_EXTRA_MODULES_PATH="$W/contrib/modules" -DBUILD_LIST="$MODULES" "${FLAGS[@]}" \
    -DCMAKE_INSTALL_PREFIX="$W/inst" -DCMAKE_INSTALL_LIBDIR=lib64
build "$W/b-opencv" install
cmake -S "$W/sharp/src" -B "$W/b-sharp" -GNinja -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$W/inst"
build "$W/b-sharp" all

LIB=$(find "$W/b-sharp" -name libOpenCvSharpExtern.so)
[ -n "$LIB" ] || { echo "ОШИБКА: библиотека не собралась" >&2; exit 1; }
strip -o "$W/lib.so" "$LIB"
# Лишняя зависимость сломала бы пакет на части дистрибутивов.
EXTRA=$(readelf -d "$W/lib.so" | grep NEEDED | grep -vE '\[(lib(stdc\+\+|m|gcc_s|c|dl|pthread|rt)\.so|ld-linux)' || true)
[ -z "$EXTRA" ] || { echo "ОШИБКА: лишние зависимости: $EXTRA" >&2; exit 1; }
install -m755 "$W/lib.so" "$OUT/libOpenCvSharpExtern.so"
ls -l "$OUT/libOpenCvSharpExtern.so"
