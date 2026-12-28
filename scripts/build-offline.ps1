# Optional: builds a single file that works without the website (double-click to open in a browser).
# It has the game data, scanner fingerprints and shared teaching built in. Not needed for the website.
param([string]$Out = "$PSScriptRoot\..\offline\Tarkov tracker.html")
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding $false
$pub = "$PSScriptRoot\..\public"
$html = [IO.File]::ReadAllText("$pub\index.html", $utf8)
$embed = { param($id, $file) if (Test-Path $file) { "<script type=`"application/json`" id=`"$id`">" + [IO.File]::ReadAllText($file, $utf8).Replace('<', '\u003c') + "</script>`n" } else { '' } }
$block = (& $embed 'embedded-data' "$pub\data.json") + (& $embed 'embedded-story' "$pub\story.json") + (& $embed 'embedded-fp' "$pub\fingerprints.json") + (& $embed 'embedded-teaching' "$pub\teaching.json") + (& $embed 'embedded-photos' "$pub\photos.json")
$marker = '<div id="toast" role="status">'
if ($html.IndexOf($marker) -lt 0) { throw 'Marker not found in index.html' }
$html = $html.Replace($marker, $block + $marker)
New-Item -ItemType Directory -Force (Split-Path $Out) | Out-Null
[IO.File]::WriteAllText($Out, $html, $utf8)
Write-Host ("Wrote {0} ({1:N0} KB)" -f $Out, ((Get-Item $Out).Length / 1KB))
