# Builds BaselineData.lua: the starting prices bundled with Forever Ledger (issue #53), so
# values and Deals work before a player's own scans have built up any history.
#
# Source: snapshots of every Forever auction house from Blizzard's Game Data API
# (/data/wow/ruleset/<r>/auctions/<house> and its commodities), saved by the maintainer's
# collector as one folder a house: <region>-<house>\<unix hour>.txt (one snapshot) and
# daily\<unix day>.txt.gz (a finished UTC day folded into one). Both hold packed items:
# "step.cheapest.typical.listed,..." in base 36, sorted by item ID, each ID a step from the
# one before, typical left out when it equals cheapest, listed when 0 (the way History.lua
# packs an hour). Cheapest = the lowest unit buyout, typical = the average of the cheapest
# 20 units, listed = units listed.
#
# Each house's last -Days days (a day is its daily file, or its snapshots folded when the
# day isn't finished yet) are folded into one entry an item: the median of each number
# over the days that list it. Run it before a release:
#   powershell -ExecutionPolicy Bypass -File tools\build-baseline.ps1
# Windows PowerShell 5.1.
param(
  [string]$Source = (Join-Path $env:USERPROFILE 'ForeverLedgerPersonal\houses'),
  [int]$Days = 14,
  [string]$Out = (Join-Path (Split-Path $PSScriptRoot -Parent) 'BaselineData.lua')
)
$ErrorActionPreference = 'Stop'

# Blizzard lists 15 houses a region, the same for every ruleset: five sets of Alliance,
# Horde and Blackwater (neutral). Which set is which realm type follows Umbral Market's
# list; only normal Alliance (111, US) is matched against our own scans so far. Keys are
# the realm types Baseline.lua reads from the realm name (ns.BaselineRealmType).
$Houses = [ordered]@{
  normal = [ordered]@{ Alliance = 111; Horde = 114; Neutral = 117 }
  pvp    = [ordered]@{ Alliance = 110; Horde = 113; Neutral = 116 }
  rp     = [ordered]@{ Alliance = 119; Horde = 120; Neutral = 121 }
  rppvp  = [ordered]@{ Alliance = 123; Horde = 124; Neutral = 125 }
}
$Regions = @('us', 'eu')

if (-not ('FlBaseline' -as [type])) {
  Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Text;
public static class FlBaseline {
  const string D = "0123456789abcdefghijklmnopqrstuvwxyz";
  static long From(string s) { long n = 0; foreach (char c in s) n = n * 36 + D.IndexOf(c); return n; }
  static string To(long n) {
    if (n <= 0) return "0";
    var c = new StringBuilder();
    while (n > 0) { c.Insert(0, D[(int)(n % 36)]); n /= 36; }
    return c.ToString();
  }
  public static SortedDictionary<long, long[]> Parse(string packed) {
    var o = new SortedDictionary<long, long[]>();
    long id = 0;
    foreach (var e in packed.Trim().Split(',')) {
      var f = e.Split('.');
      if (f.Length < 2 || f[0].Length == 0) continue;
      id += From(f[0]);
      long m = From(f[1]);
      long a = (f.Length > 2 && f[2].Length > 0) ? From(f[2]) : m;
      long q = (f.Length > 3 && f[3].Length > 0) ? From(f[3]) : 0;
      o[id] = new long[] { m, a, q };
    }
    return o;
  }
  public static string Pack(SortedDictionary<long, long[]> items) {
    var sb = new StringBuilder(); long prev = 0;
    foreach (var kv in items) {
      long m = kv.Value[0], a = kv.Value[1], q = kv.Value[2];
      if (m <= 0) continue;
      if (sb.Length > 0) sb.Append(',');
      sb.Append(To(kv.Key - prev)).Append('.').Append(To(m)).Append('.');
      if (a != m) sb.Append(To(a));
      sb.Append('.');
      if (q > 0) sb.Append(To(q));
      prev = kv.Key;
    }
    return sb.ToString();
  }
  static long Median(List<long> l) { l.Sort(); return l[(l.Count + 1) / 2 - 1]; }
  // Several packs into one: each number the median of the packs that list the item.
  public static string Fold(IList<string> packs) {
    var all = new Dictionary<long, List<long>[]>();
    foreach (var p in packs) {
      foreach (var kv in Parse(p)) {
        List<long>[] l;
        if (!all.TryGetValue(kv.Key, out l)) { l = new[] { new List<long>(), new List<long>(), new List<long>() }; all[kv.Key] = l; }
        for (int i = 0; i < 3; i++) l[i].Add(kv.Value[i]);
      }
    }
    var o = new SortedDictionary<long, long[]>();
    foreach (var kv in all) {
      long m = Median(kv.Value[0]), a = Median(kv.Value[1]);
      o[kv.Key] = new long[] { m, Math.Max(a, m), Median(kv.Value[2]) };
    }
    return Pack(o);
  }
  public static int Count(string packed) { return packed.Length == 0 ? 0 : packed.Split(',').Length; }
}
'@
}

function Read-GzText([string]$path) {
  $fs = [IO.File]::OpenRead($path)
  try {
    $gz = New-Object IO.Compression.GZipStream($fs, [IO.Compression.CompressionMode]::Decompress)
    $r = New-Object IO.StreamReader($gz, [Text.Encoding]::UTF8); $t = $r.ReadToEnd(); $r.Close(); return $t
  } finally { $fs.Close() }
}

$epoch = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
$nowSec = [long]([datetime]::UtcNow - $epoch).TotalSeconds
$today = [long][math]::Floor($nowSec / 86400)
$first = $today - $Days + 1

$sb = New-Object System.Text.StringBuilder
$built = 0
foreach ($region in $Regions) {
  foreach ($type in $Houses.Keys) {
    foreach ($side in $Houses[$type].Keys) {
      $house = $Houses[$type][$side]
      $dir = Join-Path $Source ("{0}-{1}" -f $region, $house)
      if (-not (Test-Path $dir)) { continue }
      # Each day: its daily file, else its snapshots folded.
      $dayPacks = New-Object 'System.Collections.Generic.List[string]'
      $snaps = @{}
      foreach ($f in Get-ChildItem $dir -Filter '*.txt') {
        if ($f.BaseName -match '^(\d+)$') {
          $d = [long][math]::Floor([long]$Matches[1] / 24)
          if ($d -lt $first -or $d -gt $today) { continue }
          if (-not $snaps.ContainsKey($d)) { $snaps[$d] = New-Object 'System.Collections.Generic.List[string]' }
          $snaps[$d].Add([IO.File]::ReadAllText($f.FullName))
        }
      }
      for ($d = $first; $d -le $today; $d++) {
        $daily = Join-Path $dir ("daily\{0}.txt.gz" -f $d)
        if (Test-Path $daily) { $dayPacks.Add((Read-GzText $daily)) }
        elseif ($snaps.ContainsKey($d)) { $dayPacks.Add([FlBaseline]::Fold($snaps[$d])) }
      }
      if ($dayPacks.Count -eq 0) { continue }
      $packed = [FlBaseline]::Fold($dayPacks)
      $n = [FlBaseline]::Count($packed)
      if ($n -eq 0) { continue }
      [void]$sb.AppendFormat("  [`"{0}|{1}|{2}`"] = {{ days = {3}, d = `"{4}`" }},`n", $region, $type, $side, $dayPacks.Count, $packed)
      Write-Host ("{0} {1} {2} (house {3}): {4} days, {5} items." -f $region, $type, $side, $house, $dayPacks.Count, $n)
      $built++
    }
  }
}
if ($built -eq 0) { throw "No auction house data found under $Source." }

$text = "-- Generated by tools/build-baseline.ps1 from Blizzard's auction house data. Don't edit by hand.`n" +
  "-- Starting prices (Baseline.lua): per region, realm type and faction, each item's median over the`n" +
  "-- last days of `"step.cheapest.typical.listed`" in base 36 (History.lua's packed hour).`n" +
  "local _, ns = ...`n" +
  "ns.BASELINE_DATA = { made = $nowSec, markets = {`n" + $sb.ToString() + "} }`n"
[IO.File]::WriteAllText($Out, $text, (New-Object Text.UTF8Encoding $false))
Write-Host ("Wrote {0}: {1} auction houses, {2:N0} KB." -f $Out, $built, ((Get-Item $Out).Length / 1KB))
