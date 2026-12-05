# Runs xcross with Flutter on the PATH.
# Examples (from the project folder):
#   .\tool\ios.ps1 flutter doctor
#   .\tool\ios.ps1 flutter run
# Swift on Windows finds the C headers (UCRT, Windows SDK) through the Visual
# Studio developer environment; without it the plugin build fails with
# "'stdlib.h' file not found".
$vsDevShell = "C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\Tools\Launch-VsDevShell.ps1"
if ((Test-Path $vsDevShell) -and -not $env:UniversalCRTSdkDir) {
  $here = Get-Location
  & $vsDevShell -Arch amd64 -HostArch amd64 -SkipAutomaticLocation | Out-Null
  Set-Location $here
}

# xcross needs a recent Flutter: Flutter 3.24.5's build tool cannot build iOS
# native assets without Xcode ("required define SdkRoot"). A current stable
# Flutter lives next to it, in C:\src\flutter-stable, used only for iPhone builds.
$flutterBin = if (Test-Path "C:\src\flutter-stable\bin\flutter.bat") { "C:\src\flutter-stable\bin" } else { "C:\src\flutter\flutter\bin" }
$env:Path = "$flutterBin;$env:Path"
# Visual Studio's LLVM provides an ld64.lld that can link for iOS
# (the Swift toolchain's own ld64.lld cannot).
$vsLlvm = "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Tools\Llvm\x64\bin"
if (Test-Path $vsLlvm) { $env:Path = "$vsLlvm;$env:Path" }
xcross @args
