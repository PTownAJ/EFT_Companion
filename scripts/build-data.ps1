# Builds data.json for the Tarkov tracker from the free tarkov.dev JSON API.
# Run again after a game patch (then build-fingerprints.ps1), and commit the changed files in public\.
param([string]$Mode = 'regular', [string]$Out = "$PSScriptRoot/../public/data.json")

$ErrorActionPreference = 'Stop'
$base = "https://json.tarkov.dev/$Mode"
# Windows PowerShell 5 and PowerShell 7 (any system) each have their own way to read JSON this big.
if ($PSVersionTable.PSVersion.Major -ge 7) { function Read-Json($text) { ConvertFrom-Json $text -AsHashtable } }
else {
  Add-Type -AssemblyName System.Web.Extensions
  $script:js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
  $script:js.MaxJsonLength = [int]::MaxValue
  function Read-Json($text) { $script:js.DeserializeObject($text) }
}
# Windows PowerShell reads these files with the wrong character set and garbles accents and curly quotes, so decode them here.
function Get-Text($url) { [Text.Encoding]::UTF8.GetString((Invoke-WebRequest -UseBasicParsing $url).RawContentStream.ToArray()) }
function Get-Api($name, $from = $base) {
  $raw = Get-Text "$from/$name"
  $en = (Get-Text "$from/${name}_en").Replace([string][char]0x2019, "'") # plain apostrophes, as people type them in searches
  [pscustomobject]@{ data = (Read-Json $raw)['data']; en = (Read-Json $en)['data'] }
}
function Tr($en, $key) { if ($null -eq $key) { return $null }; $v = $en.$key; if ($v) { $v } else { $key } }

# A map position as [x, z, height]
function P($o) { @([math]::Round([double]$o.x, 1), [math]::Round([double]$o.z, 1), [math]::Round([double]$o.y, 1)) }
# Where an objective is done, from the game's own trigger zones and quest item spawn points:
# z = list of { m: map; p: spots as [x, z, height]; q: 1 if a quest item can be in any of the spots; ol: outline of a large area as [x, z] corners }
function Get-Spots($o) {
  $out = @(); $seen = @{}
  foreach ($l in $o.possibleLocations) {
    if (-not $l.map -or -not $l.positions) { continue }
    $pts = @(); foreach ($q in $l.positions) { $pt = P $q; $k = "$($l.map) $pt"; if (-not $seen[$k]) { $seen[$k] = 1; $pts += ,$pt } }
    if ($pts.Count) { $out += [ordered]@{ m = $l.map; p = $pts; q = 1 } }
  }
  foreach ($z in $o.zones) {
    if (-not $z.map -or -not $z.position) { continue }
    $pt = P $z.position; $k = "$($z.map) $pt"; if ($seen[$k]) { continue }; $seen[$k] = 1
    $e = [ordered]@{ m = $z.map; p = @(,$pt) }
    if ($z.outline.Count -ge 3) {
      $xs = $z.outline | ForEach-Object { [double]$_.x } | Measure-Object -Minimum -Maximum; $zs = $z.outline | ForEach-Object { [double]$_.z } | Measure-Object -Minimum -Maximum
      if ([math]::Max($xs.Maximum - $xs.Minimum, $zs.Maximum - $zs.Minimum) -ge 8) {
        $ol = @(); foreach ($c in $z.outline) { $ol += ,@([math]::Round([double]$c.x, 1), [math]::Round([double]$c.z, 1)) }
        $e.ol = $ol
      }
    }
    $out += $e
  }
  ,$out
}

Write-Host 'Downloading tasks, hideout, traders, maps, items...'
$TaskApi = Get-Api 'tasks'; $PveApi = Get-Api 'tasks' 'https://json.tarkov.dev/pve'; $SeasonApi = Get-Api 'tasks' 'https://json.tarkov.dev/pvp-season'; $H = Get-Api 'hideout'; $R = Get-Api 'traders'; $M = Get-Api 'maps'; $I = Get-Api 'items'

$usedItems = New-Object 'System.Collections.Generic.HashSet[string]'
$traders = @(); $traderIds = @{}
foreach ($p in $R.data.GetEnumerator()) { $traderIds[$p.Key] = 1 }

$maps = @{}
foreach ($p in $M.data.maps.GetEnumerator()) { $maps[$p.Key] = Tr $M.en $p.Value.name }

# Since patch 1.1 most tasks open in groups: finish N of a trader's tasks at one loyalty level and the next group opens.
# The API gives this as a counter ("variable") per trader and loyalty level, with the tasks that count toward it, but
# without saying which level it's for. Their ids sort in the order of the levels (checked against the wiki, January 2027).
# The app reads the same requirements live: keep taskNeeds() in index.html in step with this.
$tiers = @{}
foreach ($t in @($TaskApi.data.tasks.Values) + @($PveApi.data.tasks.Values) + @($SeasonApi.data.tasks.Values)) {
  foreach ($x in $t.otherRequirements) { if ($x.type -in 'questPool', 'globalVariable') { $tiers[$t.trader] = @(@($tiers[$t.trader]) + $x.variableId | Where-Object { $_ } | Sort-Object -Unique) } }
}
# Left out: New Beginning at levels 20 and 30 (no published requirements, and the wiki doesn't list them), and Make Amends,
# which only appears after losing Lightkeeper's access. To the Light is in story.json.
$skip = '6aad73ddedf6e9696e0f60d4', '6aad73e67a336545ed0657f3'
$skipNames = '^(Make Amends|To the Light - )'

$taskTraders = @{}; $taskMaps = @{}
function Get-Tasks($api) {
$list = @()
foreach ($p in $api.data.tasks.GetEnumerator()) {
  $t = $p.Value
  if ($t.id -in $skip -or (Tr $api.en $t.name) -match $skipNames) { continue }
  $objs = @()
  foreach ($o in $t.objectives) {
    $ob = [ordered]@{ d = (Tr $api.en $o.description); t = $o.type }
    if ($o.optional) { $ob.opt = 1 }
    if ($o.maps -and $o.maps.Count) { $ob.m = @($o.maps); foreach ($x in $o.maps) { $taskMaps[$x] = 1 } }
    if ($o.type -in 'giveItem', 'plantItem', 'findItem') {
      $ob.n = $o.count; $ob.i = @($o.items); if ($o.foundInRaid) { $ob.fir = 1 }
      foreach ($x in $o.items) { [void]$usedItems.Add($x) }
    }
    if ($o.type -eq 'mark' -and $o.markerItem) { $ob.i = @($o.markerItem); $ob.n = 1; [void]$usedItems.Add($o.markerItem) }
    if ($o.type -eq 'useItem' -and $o.useAny) { $ob.i = @($o.useAny); foreach ($x in $o.useAny) { [void]$usedItems.Add($x) } }
    # qi: the quest-only item to find, hand over or stash, as [id, name]
    if ($o.questItem) { $qi = $api.data.questItems[$o.questItem]; if ($qi) { $ob.qi = @($o.questItem, (Tr $api.en $qi.name)) } }
    $spots = Get-Spots $o
    if ($spots.Count) { $ob.z = $spots }
    $objs += $ob
  }
  $keys = @()
  foreach ($k in $t.neededKeys) { $keys += [ordered]@{ m = $k.map; k = @($k.keys) }; foreach ($x in $k.keys) { [void]$usedItems.Add($x) }; if ($k.map) { $taskMaps[$k.map] = 1 } }
  $task = [ordered]@{
    id = $t.id; n = (Tr $api.en $t.name); tr = $t.trader; lv = $t.minPlayerLevel
    req = @($t.taskRequirements | Where-Object { $_.status -contains 'complete' -and $_.status -notcontains 'active' } | ForEach-Object { $_.task })
    o = $objs; w = $t.wikiLink
  }
  # act: opens once that task is started; fl: opens if that task is failed; g: [loyalty level, tasks to finish]; p: the tasks that count toward g
  $act = @($t.taskRequirements | Where-Object { $_.status -contains 'active' } | ForEach-Object { $_.task })
  $fl = @($t.taskRequirements | Where-Object { $_.status -contains 'failed' -and $_.status.Count -eq 1 } | ForEach-Object { $_.task })
  if ($act.Count) { $task.act = $act }
  if ($fl.Count) { $task.fl = $fl }
  # rf: tasks in req that may also have failed instead; x: finishing any of these means this one can't be done any more
  $rf = @($t.taskRequirements | Where-Object { $_.status -contains 'complete' -and $_.status -contains 'failed' } | ForEach-Object { $_.task })
  $lost = @($t.failConditions | Where-Object { $_.type -eq 'taskStatus' -and $_.status -contains 'complete' } | ForEach-Object { $_.task })
  if ($rf.Count) { $task.rf = $rf }
  if ($lost.Count) { $task.x = $lost }
  $gv = $t.otherRequirements | Where-Object { $_.type -in 'questPool', 'globalVariable' } | Select-Object -First 1
  if ($gv) {
    $task.g = @(([array]::IndexOf($tiers[$t.trader], $gv.variableId) + 1), $gv.value)
    if ($gv.quests) { $task.p = @($gv.quests | Sort-Object) }
  }
  if ($t.map) { $task.m = $t.map; $taskMaps[$t.map] = 1 }
  if ($t.kappaRequired) { $task.kap = 1 }
  if ($t.lightkeeperRequired) { $task.lk = 1 }
  if ($t.factionName -and $t.factionName -ne 'Any') { $task.f = $t.factionName }
  if ($keys.Count) { $task.k = $keys }
  # tl: loyalty level with the task's own trader; ol: with other traders, as [trader, level]; rep: Fence reputation, as [comparison, value]
  $lvReq = @($t.traderRequirements | Where-Object { $_.requirementType -eq 'level' })
  $tl = $lvReq | Where-Object { $_.trader -eq $t.trader } | Select-Object -First 1
  if ($tl) { $task.tl = $tl.value }
  $ol = @(); foreach ($x in $lvReq) { if ($x.trader -ne $t.trader) { $ol += ,@($x.trader, $x.value) } }
  if ($ol.Count) { $task.ol = $ol }
  $rep = $t.traderRequirements | Where-Object { $_.requirementType -eq 'reputation' } | Select-Object -First 1
  if ($rep) { $task.rep = @($rep.compareMethod, $rep.value) }
  $list += $task; $taskTraders[$t.trader] = 1
}
,$list
}
# Some tasks are only in some game modes, or differ between them. md lists the modes a version is for when it isn't all three.
$tasks = @(); $versions = @{}
foreach ($src in @(@('pvp', $TaskApi), @('season', $SeasonApi), @('pve', $PveApi))) {
  foreach ($t in (Get-Tasks $src[1])) {
    $k = $t | ConvertTo-Json -Depth 12 -Compress
    if ($versions[$k]) { $versions[$k].md += $src[0] } else { $t.md = @($src[0]); $versions[$k] = $t; $tasks += $t }
  }
}
foreach ($t in $tasks) { if ($t.md.Count -eq 3) { $t.Remove('md') } }

foreach ($p in $R.data.GetEnumerator()) {
  if (-not $taskTraders[$p.Key]) { continue }
  $tr = [ordered]@{ id = $p.Key; n = (Tr $R.en $p.Value.name); s = $p.Value.normalizedName }
  # ll: highest loyalty level. Fence goes by reputation instead.
  $top = ($p.Value.levels | ForEach-Object { $_['level'] } | Measure-Object -Maximum).Maximum
  if ($top -gt 1 -and $tr.s -ne 'fence') { $tr.ll = [int]$top }
  $traders += $tr
}

$stations = @()
foreach ($p in $H.data.GetEnumerator()) {
  $s = $p.Value; $levels = @()
  foreach ($l in ($s.levels | Sort-Object { $_['level'] })) {
    $items = @(); foreach ($rq in $l.itemRequirements) { $items += [ordered]@{ i = $rq.item; n = $rq.count; fir = [int][bool]$rq.attributes.foundInRaid }; [void]$usedItems.Add($rq.item) }
    $levels += [ordered]@{
      lv = $l.level; it = $items
      st = @($l.stationLevelRequirements | ForEach-Object { [ordered]@{ s = $_.station; lv = $_.level } })
      trq = @($l.traderRequirements | ForEach-Object { [ordered]@{ t = $_.trader; lv = $_.value } })
      sk = @($l.skillRequirements | ForEach-Object { [ordered]@{ n = (Tr $H.en $_.skill); lv = $_.level } })
    }
  }
  $stations += [ordered]@{ id = $s.id; n = (Tr $H.en $s.name); l = $levels }
}

# ---------- ammo ----------
$itemsAll = if ($I.data.items) { $I.data.items } else { $I.data }
$ammoList = @()
foreach ($kv in $itemsAll.GetEnumerator()) {
  $am = $kv.Value; $pr = $am.properties
  if (-not $pr -or $pr.propertiesType -ne 'ItemPropertiesAmmo' -or $am.types -notcontains 'ammo') { continue }
  if ($pr.ammoType -notin 'bullet', 'buckshot') { continue }
  $offer = $am.buyFromTrader | Where-Object { $_.trader } | Sort-Object { $_.minTraderLevel } | Select-Object -First 1
  $row = [ordered]@{
    id = $am.id; n = (Tr $I.en $am.name); s = (Tr $I.en $am.shortName); cal = $pr.caliber
    dmg = $pr.damage; pen = $pr.penetrationPower; ad = $pr.armorDamage; fr = [math]::Round([double]$pr.fragmentationChance * 100)
    spd = $pr.initialSpeed; pc = $pr.projectileCount
  }
  if ($pr.tracer) { $row.tr = 1 }
  if ($am.types -notcontains 'noFlea') { $row.flea = 1 }
  if ($offer) { $row.buy = @($offer.trader, [int]$offer.minTraderLevel); if ($offer.taskUnlock) { $row.buy += 1 } }
  $ammoList += $row; [void]$usedItems.Add($am.id)
}
Write-Host "Ammo: $($ammoList.Count) rounds"

# ---------- maps ----------
# Image setup from the tarkov.dev site (tile address, coordinate conversion, map author). Only the browser version shows the images.
$siteCfg = @{}
try {
  $siteRaw = Get-Text 'https://raw.githubusercontent.com/the-hideout/tarkov-dev/main/src/data/maps.json'
  foreach ($grp in (Read-Json $siteRaw)) {
    # Prefer a setup with image tiles; keep one without tiles too, for its floor data (e.g. Streets of Tarkov).
    foreach ($cfg in $grp.maps) { if ($cfg.projection -eq 'interactive' -and ($cfg.tilePath -or -not $siteCfg[$cfg.key]) -and -not ($siteCfg[$cfg.key] -and $siteCfg[$cfg.key].tilePath)) { $siteCfg[$cfg.key] = $cfg } }
  }
} catch { Write-Host "Map image setup not available: $($_.Exception.Message)" }
$mapData = @()
foreach ($kv in $M.data.maps.GetEnumerator()) {
  $mp = $kv.Value
  if ($mp.normalizedName -match 'tutorial') { continue }
  $ctypes = @(); $ctIndex = @{}
  $lc = @(); foreach ($q in $mp.lootContainers) {
    $nm = Tr $M.en $M.data.lootContainers[$q.lootContainer].name
    if (-not $ctIndex.ContainsKey($nm)) { $ctIndex[$nm] = $ctypes.Count; $ctypes += $nm }
    $lc += ,(@($ctIndex[$nm]) + (P $q.position))
  }
  $ex = @(); foreach ($q in $mp.extracts) { if ($q.position) { $ex += ,(@((Tr $M.en $q.name), [string]$q.faction) + (P $q.position)) } }
  $trn = @(); foreach ($q in $mp.transits) { if ($q.position) { $trn += ,(@((Tr $M.en $q.description)) + (P $q.position)) } }
  $sp = @(); foreach ($q in $mp.spawns) {
    if ($q.categories -notcontains 'player' -or -not $q.position) { continue }
    $side = if ($q.sides -contains 'all') { 'all' } elseif ($q.sides -contains 'pmc') { 'pmc' } else { 'scav' }
    $sp += ,((P $q.position) + @($side))
  }
  $lk = @(); foreach ($q in $mp.locks) { if ($q.position) { $lk += ,((P $q.position) + @([string]$q.key, [string]$q.lockType, [int][bool]$q.needsPower)); if ($q.key) { [void]$usedItems.Add($q.key) } } }
  $hz = @(); foreach ($q in $mp.hazards) {
    if (-not $q.position) { continue }
    $ol = @(); foreach ($o in $q.outline) { $ol += ,@([math]::Round([double]$o.x, 1), [math]::Round([double]$o.z, 1)) }
    $hz += ,(@([string]$q.hazardType) + (P $q.position) + ,$ol)
  }
  $swl = @(); foreach ($q in $mp.switches) { if ($q.position) { $swl += ,(@((Tr $M.en $q.name)) + (P $q.position)) } }
  $mg = @(); foreach ($q in $mp.stationaryWeapons) { if ($q.position) { $mg += ,(@((Tr $M.en $M.data.stationaryWeapons[$q.stationaryWeapon].shortName)) + (P $q.position)) } }
  $bs = @(); foreach ($q in $mp.bosses) {
    $mob = $M.data.mobs[$q.mob]; $locs = @()
    foreach ($sl in $q.spawnLocations) {
      $pts = @($sl.positions); if (-not $pts.Count) { $pts = @($mp.spawns | Where-Object { $_.zoneName -eq $sl.spawnKey } | ForEach-Object { $_.position }) }
      $c = $null
      if ($pts.Count) { $sx = 0.0; $sz = 0.0; foreach ($pp in $pts) { $sx += [double]$pp.x; $sz += [double]$pp.z }; $c = @([math]::Round($sx / $pts.Count, 1), [math]::Round($sz / $pts.Count, 1)) }
      $locs += ,@((Tr $M.en $sl.name), [math]::Round([double]$sl.chance, 2), $c)
    }
    $bs += [ordered]@{ n = $(if ($mob) { Tr $M.en $mob.name } else { $q.mob }); ch = [math]::Round([double]$q.spawnChance, 2); z = $locs }
  }
  $cfg = $siteCfg[$mp.normalizedName]
  if (-not $cfg) { $cfg = $siteCfg[($mp.normalizedName -replace '-21$', '')] }
  $md = [ordered]@{ id = $mp.id; n = (Tr $M.en $mp.name); rot = [int]$mp.coordinateToCardinalRotation; ct = $ctypes; ex = $ex; trn = $trn; sp = $sp; lk = $lk; hz = $hz; sw = $swl; mg = $mg; bs = $bs; lc = $lc }
  if ($mp.players) { $md.pl = [string]$mp.players } # players per raid, e.g. 9-12
  if ($cfg) {
    # Floors: each has a height range, optionally limited to building areas, and (on most maps) its own image tiles.
    $floors = @()
    foreach ($ly in $cfg.layers) {
      if (-not $ly.name) { continue }
      $exts = @()
      foreach ($e in @($ly.extents)) {
        if (-not $e -or -not $e.height) { continue }
        $bx = @(); foreach ($bb in @($e.bounds)) { if ($bb -and $bb.Count -ge 2) { $bx += ,@(@([double]$bb[0][0], [double]$bb[0][1]), @([double]$bb[1][0], [double]$bb[1][1])) } }
        $ext = [ordered]@{ h = @([double]$e.height[0], [double]$e.height[1]) }; if ($bx.Count) { $ext.b = $bx }
        $exts += $ext
      }
      $fl = [ordered]@{ n = $ly.name; ext = $exts }; if ($ly.tilePath) { $fl.tiles = $ly.tilePath }
      $floors += $fl
    }
    $md.img = [ordered]@{ tf = $cfg.transform; rot = $cfg.coordinateRotation; b = $cfg.bounds; tiles = $cfg.tilePath; ts = $cfg.tileSize; z0 = $cfg.minZoom; z1 = $cfg.maxZoom; by = $cfg.author; byLink = $cfg.authorLink; floors = $floors }
  }
  $mapData += $md
}
$mapData = @($mapData | Sort-Object { $_.n })
Write-Host ("Maps: {0} ({1} with map images)" -f $mapData.Count, @($mapData | Where-Object { $_.img }).Count)

$items = [ordered]@{}
# Sort items into broad types by walking their category chain (first match wins, most specific first).
$groupRules = [ordered]@{
  'Key' = 'key'; 'Ammo' = 'ammo'; 'Ammo container' = 'ammo'; 'Money' = 'money'
  'Meds' = 'med'; 'Medical supplies' = 'med'; 'Food and drink' = 'food'; 'Info' = 'info'
  'Electronics' = 'elec'; 'Battery' = 'elec'; 'Jewelry' = 'val'; 'Dogtags' = 'tag'
  'Tool' = 'tool'; 'Multitools' = 'tool'; 'Repair Kits' = 'tool'; 'Building material' = 'build'
  'Household goods' = 'house'; 'Lubricant' = 'fuel'; 'Fuel' = 'fuel'
  'Weapon' = 'weap'; 'Knife' = 'weap'; 'Throwable weapon' = 'weap'; 'Weapon mod' = 'weap'; 'Gear mod' = 'weap'; 'Sights' = 'weap'; 'Muzzle device' = 'weap'
  'Armored equipment' = 'gear'; 'Headwear' = 'gear'; 'Face Cover' = 'gear'; 'Headphones' = 'gear'; 'Armor Plate' = 'gear'; 'Chest rig' = 'gear'; 'Searchable item' = 'gear'; 'Helmet Gear' = 'gear'
}
$cats = $I.data.itemCategories
function Get-Group($it) {
  $c = $it.categories[0]; $guard = 0
  while ($c -and $guard -lt 12) {
    $cat = $cats[$c]; if (-not $cat) { break }
    $nm = Tr $I.en $cat.name
    if ($groupRules.Contains($nm)) { return $groupRules[$nm] }
    $c = $cat.parent; $guard++
  }
  'item'
}
$itemsData = if ($I.data.items) { $I.data.items } else { $I.data }
foreach ($id in $usedItems) {
  $it = $itemsData.$id
  if ($it) {
    # [name, shortName, width, height, type group, background colour, tarkov.dev slug]
    $items[$id] = @((Tr $I.en $it.name), (Tr $I.en $it.shortName), [int]$it.width, [int]$it.height, (Get-Group $it), [string]$it.backgroundColor, [string]$it.normalizedName)
  } else { $items[$id] = @($id, $id, 1, 1, 'item', 'default', '') }
}

$traderNames = [ordered]@{}; foreach ($p in $R.data.GetEnumerator()) { $traderNames[$p.Key] = (Tr $R.en $p.Value.name) }
$mapList = @(); foreach ($k in $taskMaps.Keys) { if ($maps[$k]) { $mapList += [ordered]@{ id = $k; n = $maps[$k] } } }
$mapList = @($mapList | Sort-Object { $_.n })

$result = [ordered]@{
  built = (Get-Date).ToString('yyyy-MM-dd'); mode = $Mode
  traders = $traders; traderNames = $traderNames; maps = $mapList; tasks = $tasks; stations = $stations; items = $items
  ammo = $ammoList; mapData = $mapData
}
New-Item -ItemType Directory -Force (Split-Path $Out) | Out-Null
$json = $result | ConvertTo-Json -Depth 12 -Compress
[IO.File]::WriteAllText($Out, $json, (New-Object Text.UTF8Encoding $false))
Write-Host ("Wrote {0}: {1} tasks, {2} stations, {3} items, {4:N0} KB" -f $Out, $tasks.Count, $stations.Count, $items.Count, ((Get-Item $Out).Length / 1KB))
