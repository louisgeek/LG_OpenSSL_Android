# LG_OpenSSL_Android

## 编译环境

```
Ubuntu
ubuntu-24.04.5.1-desktop-amd64.iso

NDK
android-ndk-r28c-linux.zip

OpenSSL
openssl-3.5.9.tar.gz
```

## NDK 下载

较新版本

https://developer.android.google.cn/ndk/downloads

较旧版本

https://github.com/android/ndk/wiki/Unsupported-Downloads 

r28c 版本 ndkVersion "28.2.13676358"

https://dl.google.com/android/repository/android-ndk-r28c-linux.zip

```
mkdir AndroidDev
cd AndroidDev
wget https://dl.google.com/android/repository/android-ndk-r28c-linux.zip
unzip android-ndk-r28c-linux.zip
```

## OpenSSL 下载

https://www.openssl.org/source/

```
wget https://github.com/openssl/openssl/releases/download/openssl-3.5.9/openssl-3.5.9.tar.gz
tar -zxvf openssl-3.5.9.tar.gz
```

## 编译


Android 官方编译说明

```
https://github.com/openssl/openssl/blob/openssl-3.5/NOTES-ANDROID.md
```

编译命令

```
export ANDROID_NDK_ROOT=/home/louis/AndroidDev/android-ndk-r28c
chmod +x build-openssl-android.sh
./build-openssl-android.sh
```

脚本用法

```
./build-openssl-android.sh                       # 默认编译 4 个架构
./build-openssl-android.sh arm64-v8a             # 只编译 arm64-v8a
./build-openssl-android.sh arm64-v8a x86_64      # 编译多个架构
./build-openssl-android.sh --clean               # 清空构建产物
./build-openssl-android.sh --help                # 查看全部说明
```

产物输出到 `./openssl-android/<arch>/`，包含 `lib/libssl.so`、`lib/libcrypto.so` 和 `include/openssl/*.h`。
