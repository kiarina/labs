param([string]$Mode = "golden")
$ErrorActionPreference = "Continue"
$root = Join-Path $env:USERPROFILE "work\ardy-native"
Set-Location (Join-Path $root "dart")
dart pub get *> (Join-Path $root "pubget.log")
$model = Join-Path $root "model"
$golden = Join-Path $root "golden"
switch ($Mode) {
  "build" {
    dart build cli -t bin/golden_check.dart -o (Join-Path $root "build") *> (Join-Path $root "build.log")
    & (Join-Path $root "build\bundle\bin\golden_check.exe") $model $golden (Join-Path $root "exe.json") 2> (Join-Path $root "exe.err")
  }
  "dml" {
    $env:PATH = (Join-Path $root "ort-dml") + ";" + $env:PATH
    $env:ARDY_BACKEND = "direct"
    $env:ORT_LIBRARY = Join-Path $root "ort-dml\onnxruntime.dll"
    $env:ORT_PROVIDER = "dml"
    $env:ORT_API_VERSION = "24"
    & (Join-Path $root "build\bundle\bin\golden_check.exe") $model $golden (Join-Path $root "dml.json") 2> (Join-Path $root "dml.err")
  }
  "dmlcpu" {
    $env:PATH = (Join-Path $root "ort-dml") + ";" + $env:PATH
    $env:ARDY_BACKEND = "direct"
    $env:ORT_LIBRARY = Join-Path $root "ort-dml\onnxruntime.dll"
    $env:ORT_PROVIDER = "cpu"
    $env:ORT_API_VERSION = "24"
    & (Join-Path $root "build\bundle\bin\golden_check.exe") $model $golden (Join-Path $root "dmlcpu.json") 2> (Join-Path $root "dmlcpu.err")
  }
  default {
    dart run bin/golden_check.dart $model $golden (Join-Path $root "golden.json") 2> (Join-Path $root "golden.err")
  }
}
