# Builds app\fingerprints.json for the stash scanner.
# For every item it downloads tarkov.dev's stash-tile picture into a temporary cache and reduces it to
# numbers only: a 64-bit light/dark pattern and a 4x4 grid of average colours. No picture is stored in the app.
# Run after build-data.ps1, then commit public\fingerprints.json.
param(
  [string]$Out = "$PSScriptRoot\..\public\fingerprints.json",
  [string]$Cache = "$env:TEMP\tarkov-tracker-cache",
  [string]$Mode = 'regular'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web.Extensions, PresentationCore, WindowsBase, System.Net.Http
$js = New-Object System.Web.Script.Serialization.JavaScriptSerializer; $js.MaxJsonLength = [int]::MaxValue

Add-Type -ReferencedAssemblies PresentationCore, WindowsBase, System.Xaml -TypeDefinition @'
using System;
using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;
public static class StashPrint {
  // Must match fingerprint() in index.html exactly.
  // Item area used: 8%-92% across, 18%-82% down (skips the short name and stack/FIR corner marks).
  public static string[] Make(byte[] file) {
    var dec = BitmapDecoder.Create(new MemoryStream(file), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
    BitmapSource src = new FormatConvertedBitmap(dec.Frames[0], PixelFormats.Bgr24, null, 0);
    int W = src.PixelWidth, H = src.PixelHeight, stride = W * 3;
    var px = new byte[stride * H]; src.CopyPixels(px, stride, 0);
    // integral images
    var ir = new double[(W + 1) * (H + 1)]; var ig = new double[(W + 1) * (H + 1)]; var ib = new double[(W + 1) * (H + 1)];
    for (int y = 0; y < H; y++) { double sr = 0, sg = 0, sb = 0;
      for (int x = 0; x < W; x++) { int o = y * stride + x * 3; sb += px[o]; sg += px[o + 1]; sr += px[o + 2];
        int k = (y + 1) * (W + 1) + x + 1, u = y * (W + 1) + x + 1;
        ir[k] = ir[u] + sr; ig[k] = ig[u] + sg; ib[k] = ib[u] + sb; } }
    Func<double,double,double,double,double[]> avg = (ax, ay, bx, by) => {
      int x0 = (int)Math.Floor(ax), y0 = (int)Math.Floor(ay);
      int x1 = Math.Max(x0 + 1, (int)Math.Round(bx)), y1 = Math.Max(y0 + 1, (int)Math.Round(by));
      x0 = Math.Max(0, Math.Min(W - 1, x0)); y0 = Math.Max(0, Math.Min(H - 1, y0)); x1 = Math.Max(x0 + 1, Math.Min(W, x1)); y1 = Math.Max(y0 + 1, Math.Min(H, y1));
      double n = (x1 - x0) * (y1 - y0);
      Func<double[], double> s = a => a[y1 * (W + 1) + x1] - a[y0 * (W + 1) + x1] - a[y1 * (W + 1) + x0] + a[y0 * (W + 1) + x0];
      return new double[] { s(ir) / n, s(ig) / n, s(ib) / n };
    };
    double U0 = 0.08, U1 = 0.92, V0 = 0.18, V1 = 0.82;
    Func<int,int,int,int,double[]> cell = (i, j, N, M) => {
      double ua = U0 + (U1 - U0) * i / N, ub = U0 + (U1 - U0) * (i + 1) / N;
      double va = V0 + (V1 - V0) * j / M, vb = V0 + (V1 - V0) * (j + 1) / M;
      return avg(ua * W, va * H, ub * W, vb * H);
    };
    // 9x8 grey for the light/dark pattern
    var bits = new System.Text.StringBuilder(); int nib = 0, nb = 0;
    for (int j = 0; j < 8; j++) {
      double[] g = new double[9];
      for (int i = 0; i < 9; i++) { var c = cell(i, j, 9, 8); g[i] = (299 * c[0] + 587 * c[1] + 114 * c[2]) / 1000.0; }
      for (int i = 0; i < 8; i++) { nib = (nib << 1) | (g[i] < g[i + 1] ? 1 : 0); nb++; if (nb == 4) { bits.Append(nib.ToString("x")); nib = 0; nb = 0; } }
    }
    var col = new byte[48]; int p = 0;
    for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) { var c = cell(i, j, 4, 4); col[p++] = (byte)Math.Round(c[0]); col[p++] = (byte)Math.Round(c[1]); col[p++] = (byte)Math.Round(c[2]); }
    return new string[] { bits.ToString(), Convert.ToBase64String(col) };
  }
}
'@

function Tr($en, $key) { if ($null -eq $key) { return $null }; $v = $en[$key]; if ($v) { $v } else { $key } }
Write-Host 'Downloading item list...'
# decoded here because Windows PowerShell garbles accents and curly quotes in these files
function Get-Text($url) { [Text.Encoding]::UTF8.GetString((Invoke-WebRequest -UseBasicParsing $url).RawContentStream.ToArray()) }
$itemsAll = $js.DeserializeObject((Get-Text "https://json.tarkov.dev/$Mode/items"))['data']['items']
$itemsEn = $js.DeserializeObject((Get-Text "https://json.tarkov.dev/$Mode/items_en").Replace([string][char]0x2019, "'"))['data']
$list = @($itemsAll.Values | Where-Object { $_.types -notcontains 'preset' -and $_.gridImageLink -and $_.width -and $_.height })
Write-Host "Items to fingerprint: $($list.Count)"

New-Item -ItemType Directory -Force $Cache | Out-Null
$http = New-Object System.Net.Http.HttpClient; $http.Timeout = [TimeSpan]::FromSeconds(60)
$todo = @($list | Where-Object { -not (Test-Path (Join-Path $Cache "$($_.id).webp")) })
Write-Host "Downloading $($todo.Count) pictures to the cache ($Cache)..."
for ($i = 0; $i -lt $todo.Count; $i += 24) {
  $batch = $todo[$i..([Math]::Min($i + 23, $todo.Count - 1))]
  $tasks = @(foreach ($it in $batch) { $http.GetByteArrayAsync($it.gridImageLink) })
  for ($k = 0; $k -lt $tasks.Count; $k++) {
    try { [IO.File]::WriteAllBytes((Join-Path $Cache "$($batch[$k].id).webp"), $tasks[$k].GetAwaiter().GetResult()) } catch { Write-Host "  skipped $($batch[$k].id): $($_.Exception.InnerException.Message)" }
  }
  if (($i / 24) % 20 -eq 0) { Write-Host "  $([Math]::Min($i + 24, $todo.Count)) / $($todo.Count)" }
}

$rows = New-Object System.Collections.ArrayList; $bad = 0
foreach ($it in $list) {
  $f = Join-Path $Cache "$($it.id).webp"; if (-not (Test-Path $f)) { continue }
  try { $fp = [StashPrint]::Make([IO.File]::ReadAllBytes($f)) } catch { $bad++; continue }
  [void]$rows.Add(@($it.id, (Tr $itemsEn $it.name), (Tr $itemsEn $it.shortName), [int]$it.width, [int]$it.height, $fp[0], $fp[1]))
}
$outObj = [ordered]@{ v = 1; built = (Get-Date).ToString('yyyy-MM-dd'); items = $rows }
[IO.File]::WriteAllText($Out, ($outObj | ConvertTo-Json -Depth 5 -Compress), (New-Object Text.UTF8Encoding $false))
Write-Host ("Wrote {0}: {1} items ({2} could not be read), {3:N0} KB" -f $Out, $rows.Count, $bad, ((Get-Item $Out).Length / 1KB))
