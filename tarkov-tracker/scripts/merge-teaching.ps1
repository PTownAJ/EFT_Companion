# Merges teaching files exported from the app ("Export my teaching") into public\teaching.json,
# the shared teaching every copy of the app downloads.
# Put exported files in teaching-inbox\, run this script, check the summary, then commit public\teaching.json.
# Merged files are moved to teaching-inbox\merged\ so they aren't added twice.
param(
  [string]$Inbox = "$PSScriptRoot\..\teaching-inbox",
  [string]$SharedFile = "$PSScriptRoot\..\public\teaching.json",
  [string]$Fingerprints = "$PSScriptRoot\..\public\fingerprints.json"
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding $false
$known = @{}; foreach ($r in (Get-Content $Fingerprints -Raw | ConvertFrom-Json).items) { $known[$r[0]] = $r[1] }
# (PowerShell names ignore case, so the file path and its contents need different names)
$sharedData = if (Test-Path $SharedFile) { Get-Content $SharedFile -Raw | ConvertFrom-Json } else { [pscustomobject]@{ v = 1; examples = @() } }
$list = New-Object System.Collections.ArrayList; $seen = @{}
foreach ($e in @($sharedData.examples | Where-Object { $null -ne $_ })) { $k = "$($e[0])|$($e[1])|$($e[2])|$($e[3])"; if (-not $seen[$k]) { $seen[$k] = 1; [void]$list.Add(@($e[0], [int64]$e[1], [int64]$e[2], [string]$e[3])) } }
$files = @(Get-ChildItem $Inbox -Filter *.json -File -ErrorAction SilentlyContinue)
if (-not $files.Count) { Write-Host "No exported teaching files in $Inbox"; return }
New-Item -ItemType Directory -Force (Join-Path $Inbox 'merged') | Out-Null
$added = 0; $skipped = 0; $perItem = @{}
foreach ($file in $files) {
  try { $t = Get-Content $file.FullName -Raw | ConvertFrom-Json } catch { Write-Host "  $($file.Name): not a teaching file, left in place"; continue }
  if ($t.kind -ne 'tarkov-tracker-teaching') { Write-Host "  $($file.Name): not a teaching file, left in place"; continue }
  foreach ($e in @($t.examples | Where-Object { $null -ne $_ })) {
    # each example: [itemId, patternHigh, patternLow, coloursBase64]; ignore anything malformed or unknown
    if ($e.Count -ne 4 -or -not $known.ContainsKey([string]$e[0]) -or ([string]$e[3]).Length -ne 64) { $skipped++; continue }
    $k = "$($e[0])|$($e[1])|$($e[2])|$($e[3])"; if ($seen[$k]) { $skipped++; continue }
    $seen[$k] = 1; [void]$list.Add(@([string]$e[0], [int64]$e[1], [int64]$e[2], [string]$e[3])); $added++
    $perItem[$known[[string]$e[0]]]++
  }
  Move-Item $file.FullName (Join-Path $Inbox "merged\$($file.Name)") -Force
}
$out = [ordered]@{ v = 1; updated = (Get-Date).ToString('yyyy-MM-dd'); examples = $list }
[IO.File]::WriteAllText($SharedFile, ($out | ConvertTo-Json -Depth 4 -Compress), $utf8)
Write-Host "Added $added example(s), skipped $skipped duplicate or invalid. Shared teaching now has $($list.Count)."
$perItem.GetEnumerator() | Sort-Object Name | ForEach-Object { Write-Host ("  {0}: +{1}" -f $_.Name, $_.Value) }
