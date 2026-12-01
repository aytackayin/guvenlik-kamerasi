@echo off
rem Android APK'lerini derler (her islemci mimarisi icin ayri, kucuk APK).
rem Cikti: dist\GuvenlikKamerasi-<surum>-android-<mimari>.apk
rem Surum mobil\uygulama\pubspec.yaml icindeki "version:" satirindan okunur.
rem Gerekenler H:\Gelistirme altinda: jdk21, android-sdk, flutter, imza (surum anahtari).
rem Proje yolundaki Turkce harfler Dart/Kotlin derleyicilerini bozdugu icin proje once
rem H:\Gelistirme\gk klasorune aynalanir (robocopy), derleme orada yapilir.
setlocal
set GEL=H:\Gelistirme
set JAVA_HOME=%GEL%\jdk21
set ANDROID_HOME=%GEL%\android-sdk
set TMP=%GEL%\tmp
set TEMP=%GEL%\tmp
set JAVA_TOOL_OPTIONS=-Djdk.net.unixdomain.tmpdir=%GEL%\tmp -Djava.io.tmpdir=%GEL%\tmp
set PATH=%GEL%\flutter\bin;%JAVA_HOME%\bin;%PATH%
if not exist "%GEL%\tmp" mkdir "%GEL%\tmp"
if not exist "%~dp0uygulama\android\key.properties" (
  echo HATA: mobil\uygulama\android\key.properties yok. Surum anahtari olmadan guncellemeler kurulamaz.
  echo Yedek: %GEL%\imza\key.properties
  exit /b 1
)

for /f "tokens=2 delims=:+ " %%v in ('findstr /b "version:" "%~dp0uygulama\pubspec.yaml"') do set SURUM=%%v

robocopy "%~dp0uygulama" "%GEL%\gk" /MIR /XD build .dart_tool .gradle .idea /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 exit /b 1

cd /d "%GEL%\gk"
call flutter build apk --release --split-per-abi || exit /b 1
if not exist "%~dp0..\dist" mkdir "%~dp0..\dist"
for %%a in (arm64-v8a armeabi-v7a x86_64) do (
  copy /y "build\app\outputs\flutter-apk\app-%%a-release.apk" "%~dp0..\dist\GuvenlikKamerasi-%SURUM%-android-%%a.apk" >nul
)
echo.
echo Hazir: dist\GuvenlikKamerasi-%SURUM%-android-*.apk
echo Yayinlamak icin (masaustu guncelleyicisi karismasin diye --latest=false):
echo   gh release create android-v%SURUM% dist\GuvenlikKamerasi-%SURUM%-android-*.apk --latest=false --title "Guvenlik Kamerasi Android %SURUM%"
