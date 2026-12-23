# Builds the single-file browser version: app\index.html with app\data.json built in.
# Open the result in Chrome or Edge. Item pictures load from tarkov.dev while you use it.
param([string]$Out = "$PSScriptRoot\Tarkov tracker.html")

$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding $false
$html = [IO.File]::ReadAllText("$PSScriptRoot\app\index.html", $utf8)
$data = [IO.File]::ReadAllText("$PSScriptRoot\app\data.json", $utf8).Replace('<', '\u003c')

$marker = '<div id="toast" role="status">'
if ($html.IndexOf($marker) -lt 0) { throw "Marker not found in index.html" }
$block = '<script type="application/json" id="embedded-data">' + $data + "</script>`n"
# Stash scanner fingerprints (numbers only), from build-fingerprints.ps1.
$fpFile = "$PSScriptRoot\app\fingerprints.json"
if (Test-Path $fpFile) { $block += '<script type="application/json" id="embedded-fp">' + [IO.File]::ReadAllText($fpFile, $utf8).Replace('<', '\u003c') + "</script>`n" }
else { Write-Host 'No fingerprints.json: the stash scanner will be off. Run build-fingerprints.ps1 first.' }
$html = $html.Replace($marker, $block + $marker)

[IO.File]::WriteAllText($Out, $html, $utf8)
Write-Host ("Wrote {0} ({1:N0} KB)" -f $Out, ((Get-Item $Out).Length / 1KB))
