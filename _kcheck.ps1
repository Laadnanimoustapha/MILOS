$ErrorActionPreference = 'Stop'

$sdk     = 'C:\Users\test\AppData\Local\Android\sdk\platforms\android-36\android.jar'
$widget  = 'c:\Users\test\Desktop\PROJECTIME\MILOS\android\app\src\main\kotlin\com\example\milos\widgets'
$main    = 'c:\Users\test\Desktop\PROJECTIME\MILOS\android\app\src\main\kotlin\com\example\milos\MainActivity.kt'
$out     = 'c:\Users\test\Desktop\PROJECTIME\MILOS\_kcheck'

# Kotlin 2.4.0 compiler, already in the Gradle cache.
$emb = Get-ChildItem "$env:USERPROFILE\.gradle\caches\modules-2\files-2.1\org.jetbrains.kotlin\kotlin-compiler-embeddable\2.4.0" -Recurse -Filter '*.jar' | Select-Object -First 1
$std = Get-ChildItem "$env:USERPROFILE\.gradle\caches\modules-2\files-2.1\org.jetbrains.kotlin\kotlin-stdlib\2.4.0" -Recurse -Filter '*.jar' -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'sources|javadoc' } | Select-Object -First 1

if (-not $emb) { 'NO COMPILER'; exit 1 }
"compiler: $($emb.Name)"
"stdlib  : $(if($std){$std.Name}else{'(none)'})"

# home_widget classes: use the plugin's compiled AAR/classes if present, else
# we only need the API surface for a syntax check, so stub is unnecessary when
# we compile against the plugin's source jar-free classpath below.
$cp = @($sdk)
if ($std) { $cp += $std.FullName }

New-Item -ItemType Directory -Force -Path $out | Out-Null

$files = @(Get-ChildItem "$widget\*.kt" | ForEach-Object { $_.FullName }) + @($main)

"--- files ---"
$files | ForEach-Object { '  ' + (Split-Path $_ -Leaf) }
''

$argFile = Join-Path $out 'args.txt'
Set-Content -Path $argFile -Value ($files -join "`n") -Encoding UTF8

& java -cp $emb.FullName org.jetbrains.kotlin.cli.jvm.K2JVMCompiler `
    "-classpath" ($cp -join ';') `
    "-d" "$out\classes" `
    "-nowarn" `
    "@$argFile" 2>&1 |
  Select-Object -First 60

"EXIT=$LASTEXITCODE"