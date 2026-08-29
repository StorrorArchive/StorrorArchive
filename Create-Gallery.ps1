# =============================================================
# Storror Gallery & Calendar Generator
# =============================================================

$thumbFolder         = "YOUR_PATH_HERE\Storror Archive\Thumbnails"         # <-- edit YOUR_PATH_HERE
$thumbFolderJoin     = "YOUR_PATH_HERE\Storror Archive\Thumbnails-Join"    # <-- edit YOUR_PATH_HERE
$thumbFolderPlus     = "YOUR_PATH_HERE\Storror Archive\Thumbnails-Plus"    # <-- edit YOUR_PATH_HERE
$thumbFolderPreview  = "YOUR_PATH_HERE\Storror Archive\Thumbnails-Preview" # <-- edit YOUR_PATH_HERE
$outputFolder    = Split-Path $thumbFolder -Parent
$assetsFolder    = "$outputFolder\Assets"
$videosFolder    = "$outputFolder\Videos"
$videosPublic    = "$videosFolder\Public"
$videosJoin      = "$videosFolder\Join"
$videosPlus      = "$videosFolder\Storror+"
$galleryOutput   = "$assetsFolder\Gallery.html"
$calendarOutput  = "$assetsFolder\Calendar.html"
$listOutput      = "$assetsFolder\List.html"
$missingOutput   = "$assetsFolder\Missing-Videos.html"

New-Item -ItemType Directory -Force -Path $assetsFolder | Out-Null
New-Item -ItemType Directory -Force -Path $videosPublic, $videosJoin, $videosPlus | Out-Null

$version     = "v4.01"
$currentDate = Get-Date -Format "dd-MM-yyyy"

function EscHtml($s) {
    if ($null -eq $s) { return '' }
    $s -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;' -replace '"','&quot;' -replace "'","&#39;"
}

# Percent-encode each path segment so #, spaces, etc. work in img src and data-thumb URLs
function EscUrlPath($path) {
    if ($null -eq $path -or $path -eq '') { return '' }
    ($path -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
}

function EscUrlAttr($path) {
    EscHtml (EscUrlPath $path)
}

# Normalises YYYY-M-D or YYYY-MM-DD to YYYY-MM-DD
function Normalize-DateStr($dateStr) {
    if ($dateStr -match '^(\d{4})-(\d{1,2})-(\d{1,2})$') {
        return ('{0}-{1:D2}-{2:D2}' -f [int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
    }
    return $dateStr
}

# True when a date is missing or incomplete (e.g. 2018-05-??)
function Test-NeedsDate($dateStr) {
    if (-not $dateStr) { return $true }
    if ([string]$dateStr -match '\?') { return $true }
    return $false
}

# True when the video file is not in the archive (excludes [no-thumbnail] markers â€” those are archived, just missing a thumb)
function Test-NotInArchive($v) {
    if ($v.ThumbPath -match '(?i)\[no-thumbnail\]') { return $false }
    if ($v.ThumbPath -match '(?i)\[no-video\]') { return $true }
    return -not $v.IsArchived
}

function Test-InArchive($v) {
    return -not (Test-NotInArchive $v)
}

# Stable id for favourites (YouTube id when available; otherwise type|date|title)
function Get-VideoFavId($v) {
    if ($v.YoutubeUrl -match '[?&]v=([A-Za-z0-9_-]{11})') { return $Matches[1] }
    if ($v.ThumbPath -match '\[([A-Za-z0-9_-]{11})\]') { return $Matches[1] }
    $d = if ($v.Date) { $v.Date } else { '' }
    $t = if ($v.Title) { $v.Title } else { '' }
    return "$($v.ContentType)|$d|$t"
}

# Returns path used in HTML img tags (non-image [no-thumbnail] markers use the placeholder image)
function Resolve-ThumbDisplayPath($thumb, $leaf, $noThumbnail) {
    $isImage = $thumb.Extension -match '\.(jpe?g|webp|png)$'
    if ($noThumbnail -and -not $isImage) {
        $localPh = Join-Path (Split-Path $thumb.FullName -Parent) 'Thumbnail unavailable.png'
        if (Test-Path $localPh) { return "../$leaf/Thumbnail unavailable.png" }
        return '../Thumbnails/Thumbnail unavailable.png'
    }
    return "../$leaf/$($thumb.Name)"
}

# Returns sorted array of thumbnail / marker files from a folder
function Get-ThumbFiles($folder) {
    if (-not (Test-Path $folder)) { return @() }
    @(Get-ChildItem -Path $folder |
        Where-Object {
            ($_.Name -notmatch '^Thumbnail unavailable') -and (
                ($_.Extension -match '\.(jpe?g|webp|png)$') -or
                ($_.Name -match '(?i)\[no-thumbnail\]')
            )
        } |
        Sort-Object Name)
}

# Parses a thumbnail filename (without extension); returns $null if invalid
function Parse-ThumbBase($base) {
    $noThumb = $false
    $noVideo = $false
    if ($base -match '(?i)\[no-thumbnail\]') {
        $noThumb = $true
        # Strip [no-thumbnail] and anything after it (e.g. " - Copy", " - Copy (2)")
        $base = ($base -replace '(?i)\s*\[no-thumbnail\].*$', '').TrimEnd().TrimEnd('-').Trim()
    }
    if ($base -match '(?i)\[no-video\]') {
        $noVideo = $true
        $base = ($base -replace '(?i)\s*\[no-video\].*$', '').TrimEnd().TrimEnd('-').Trim()
    }
    $date = $null; $title = $null; $ytId = $null
    if      ($base -match '^(\d{4}-\d{1,2}-\d{1,2}) - (.+?)\s*\[([A-Za-z0-9_-]{11})\]$') { $date = Normalize-DateStr $Matches[1]; $title = $Matches[2].Trim(); $ytId = $Matches[3] }
    elseif  ($base -match '^(\d{4}-\d{1,2}-\d{1,2}) - (.+)$')                             { $date = Normalize-DateStr $Matches[1]; $title = ($Matches[2] -replace '\s*\[.*\]$', '').Trim(); $ytId = $null }
    elseif  (($noThumb -or $noVideo) -and $base.Length -gt 0)                            { $date = ''; $title = $base.Trim(); $ytId = $null }
    else { return $null }
    [PSCustomObject]@{ Date = $date; Title = $title; YtId = $ytId; NoThumbnail = $noThumb; NoVideo = $noVideo }
}

function Get-YearMonth($date) {
    if ($date -and $date.Length -ge 7) { return $date.Substring(0, 7) }
    return 'unknown'
}

function Get-JsonField($obj, [string]$name) {
    if (-not $obj.PSObject.Properties[$name]) { return '' }
    $val = $obj.$name
    if ($null -eq $val) { return '' }
    return ([string]$val).Trim()
}

function Get-VideoDisplayTitle($v) {
    if ($v.Title) { return $v.Title }
    if ($v.YoutubeUrl -match 'v=([A-Za-z0-9_-]{11})') { return $Matches[1] }
    if ($v.Date) { return "Video ($($v.Date))" }
    return 'Unknown video'
}

function Get-VideoFolderLeaf($contentType) {
    switch ($contentType) {
        'join'  { 'Join' }
        'plus'  { 'Storror+' }
        default { 'Public' }
    }
}

function Get-ThumbStemFromName($fileName) {
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($fileName)
    $stem = ($stem -replace '(?i)\s*\[no-thumbnail\].*$', '').TrimEnd().TrimEnd('-').Trim()
    $stem = ($stem -replace '(?i)\s*\[no-video\].*$', '').TrimEnd().TrimEnd('-').Trim()
    return $stem
}

function Get-LocalVideoRelPath($contentType, $stem) {
    if (-not $stem) { return $null }
    $leaf = Get-VideoFolderLeaf $contentType
    return "../Videos/$leaf/$stem.mp4"
}

function Count-LocalVideoFiles($folder) {
    if (-not (Test-Path $folder)) { return 0 }
    @((Get-ChildItem -Path $folder -File -ErrorAction SilentlyContinue) |
        Where-Object { $_.Extension -match '\.(mp4|webm|mov|mkv|m4v)$' }).Count
}

# Scans a thumbnail folder and returns PSCustomObjects with ContentType set
function Scan-ThumbFolder($folder, $contentType, $excludeIds) {
    if (-not (Test-Path $folder)) { return @() }
    $leaf    = Split-Path $folder -Leaf
    $files   = Get-ThumbFiles $folder
    $entries = [System.Collections.Generic.List[object]]::new()

    foreach ($thumb in $files) {
        $base   = [System.IO.Path]::GetFileNameWithoutExtension($thumb.Name)
        $parsed = Parse-ThumbBase $base
        if (-not $parsed) {
            if ($base -match '(?i)\[no-thumbnail\]') {
                Write-Host "  Skipped [no-thumbnail] (unrecognised name): $($thumb.Name)" -ForegroundColor DarkYellow
            }
            elseif ($base -match '(?i)\[no-video\]') {
                Write-Host "  Skipped [no-video] (unrecognised name): $($thumb.Name)" -ForegroundColor DarkYellow
            }
            continue
        }
        if ($parsed.YtId -and ($excludeIds -contains $parsed.YtId)) { continue }
        $thumbStem = Get-ThumbStemFromName $thumb.Name
        $entries.Add([PSCustomObject]@{
            Date           = $parsed.Date
            YearMonth      = Get-YearMonth $parsed.Date
            Title          = $parsed.Title
            ThumbPath      = Resolve-ThumbDisplayPath $thumb $leaf $parsed.NoThumbnail
            YoutubeUrl     = if ($parsed.YtId -and $contentType -ne 'plus') { "https://www.youtube.com/watch?v=$($parsed.YtId)" } else { $null }
            WaybackUrl     = $null
            StorrorPlusUrl = $null
            IsArchived     = -not $parsed.NoThumbnail -and -not $parsed.NoVideo
            HasThumbnail   = -not $parsed.NoThumbnail
            ContentType    = $contentType
            LocalVideoPath = if (-not $parsed.NoThumbnail -and -not $parsed.NoVideo) { Get-LocalVideoRelPath $contentType $thumbStem } else { $null }
            _YtId          = $parsed.YtId
            _NoVideo       = $parsed.NoVideo
        })
    }

    # If a real archived thumb exists for the same YouTube ID or date+title, skip placeholders / [no-video] markers
    $realIds = @{}; $realKeys = @{}
    foreach ($e in $entries) {
        if ($e.IsArchived) {
            if ($e._YtId) { $realIds[$e._YtId] = $true }
            $realKeys["$($e.Date)|$($e.Title)"] = $true
        }
    }
    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $entries) {
        if (-not $e.HasThumbnail -and $e._YtId -and $realIds.ContainsKey($e._YtId)) {
            Write-Host "  Skipping [no-thumbnail] (real thumb exists): $($e.Title)" -ForegroundColor DarkYellow
            continue
        }
        if (-not $e.HasThumbnail -and $realKeys.ContainsKey("$($e.Date)|$($e.Title)")) {
            Write-Host "  Skipping [no-thumbnail] (real thumb exists): $($e.Title)" -ForegroundColor DarkYellow
            continue
        }
        if ($e._NoVideo -and $e._YtId -and $realIds.ContainsKey($e._YtId)) {
            Write-Host "  Skipping [no-video] (archived thumb exists): $($e.Title)" -ForegroundColor DarkYellow
            continue
        }
        if ($e._NoVideo -and $realKeys.ContainsKey("$($e.Date)|$($e.Title)")) {
            Write-Host "  Skipping [no-video] (archived thumb exists): $($e.Title)" -ForegroundColor DarkYellow
            continue
        }
        $result.Add([PSCustomObject]@{
            Date           = $e.Date
            YearMonth      = $e.YearMonth
            Title          = $e.Title
            ThumbPath      = $e.ThumbPath
            YoutubeUrl     = $e.YoutubeUrl
            WaybackUrl     = $e.WaybackUrl
            StorrorPlusUrl = $e.StorrorPlusUrl
            IsArchived     = $e.IsArchived
            HasThumbnail   = $e.HasThumbnail
            ContentType    = $e.ContentType
            LocalVideoPath = $e.LocalVideoPath
        })
    }
    @($result)
}

# Loads an unarchived JSON file and returns {Videos, Ids}
function Load-UnarchivedJson($jsonPath, $contentType, $thumbFiles, $leaf) {
    if (-not (Test-Path $jsonPath)) { return [PSCustomObject]@{ Videos=@(); Ids=@() } }
    $rawJson = Get-Content $jsonPath -Raw | ConvertFrom-Json
    if ($null -eq $rawJson) { return [PSCustomObject]@{ Videos=@(); Ids=@() } }
    $ids = @($rawJson | ForEach-Object { Get-JsonField $_ 'youtubeId' } | Where-Object { $_ })
    $videos = @(foreach ($v in $rawJson) {
        $dateRaw  = Get-JsonField $v 'date'
        $titleRaw = Get-JsonField $v 'title'
        $ytIdRaw  = Get-JsonField $v 'youtubeId'

        if (-not $dateRaw -and -not $titleRaw -and -not $ytIdRaw) { continue }

        $date = ''
        if ($dateRaw) {
            if ($dateRaw -match '^(\d{4}-\d{1,2}-\d{1,2})') {
                $date = Normalize-DateStr $Matches[1]
            } else {
                $date = $dateRaw
            }
        }

        $yt    = if ($ytIdRaw) { "https://www.youtube.com/watch?v=$ytIdRaw" } else { $null }
        $wbRaw = Get-JsonField $v 'waybackUrl'
        $wb    = if ($wbRaw) { $wbRaw } else { $null }
        $spRaw = Get-JsonField $v 'storrorPlusUrl'
        $spUrl = if ($spRaw) { $spRaw } else { $null }
        $tp       = "../Thumbnails/Thumbnail unavailable.png"
        $hasThumb = $false
        if ($ytIdRaw -and @($thumbFiles).Count -gt 0) {
            $matched = @($thumbFiles) | Where-Object { $_.Name -match "\[$([regex]::Escape($ytIdRaw))\]" } | Select-Object -First 1
            $label   = if ($titleRaw) { $titleRaw } else { $ytIdRaw }
            if ($matched) {
                $tp       = "../$leaf/$($matched.Name)"
                $hasThumb = $true
                Write-Host "  Thumb found for unarchived $contentType`: $label" -ForegroundColor DarkYellow
            }
        }
        [PSCustomObject]@{
            Date           = $date
            YearMonth      = Get-YearMonth $date
            Title          = $titleRaw
            ThumbPath      = $tp
            YoutubeUrl     = $yt
            WaybackUrl     = $wb
            StorrorPlusUrl = $spUrl
            IsArchived     = $false
            HasThumbnail   = $hasThumb
            ContentType    = $contentType
            LocalVideoPath = $null
        }
    })
    [PSCustomObject]@{ Videos=$videos; Ids=$ids }
}

# =============================================================
# LOAD ALL DATA
# =============================================================

$thumbsPub  = Get-ThumbFiles $thumbFolder
$thumbsJoin = Get-ThumbFiles $thumbFolderJoin
$thumbsPlus = Get-ThumbFiles $thumbFolderPlus

$uPub  = Load-UnarchivedJson "$assetsFolder\unarchived.json"      'public' $thumbsPub  'Thumbnails'
$uJoin = Load-UnarchivedJson "$assetsFolder\unarchived-join.json" 'join'   $thumbsJoin 'Thumbnails-Join'
$uPlus = Load-UnarchivedJson "$assetsFolder\unarchived-plus.json" 'plus'   $thumbsPlus 'Thumbnails-Plus'

Write-Host "Unarchived  public:$(@($uPub.Videos).Count)  join:$(@($uJoin.Videos).Count)  plus:$(@($uPlus.Videos).Count)" -ForegroundColor Yellow

$allUnarchivedIds = @($uPub.Ids) + @($uJoin.Ids) + @($uPlus.Ids)

$archivedPub  = Scan-ThumbFolder $thumbFolder     'public' $allUnarchivedIds
$archivedJoin = Scan-ThumbFolder $thumbFolderJoin 'join'   $allUnarchivedIds
$archivedPlus = Scan-ThumbFolder $thumbFolderPlus 'plus'   $allUnarchivedIds

$cntPub      = @($archivedPub  | Where-Object { Test-InArchive $_ }).Count
$cntJoin     = @($archivedJoin | Where-Object { Test-InArchive $_ }).Count
$cntPlus     = @($archivedPlus | Where-Object { Test-InArchive $_ }).Count
$noVideoPub  = @($archivedPub  | Where-Object { -not $_.IsArchived -and $_.HasThumbnail }).Count
$noVideoJoin = @($archivedJoin | Where-Object { -not $_.IsArchived -and $_.HasThumbnail }).Count
$noVideoPlus = @($archivedPlus | Where-Object { -not $_.IsArchived -and $_.HasThumbnail }).Count
$cntMissPub  = @($uPub.Videos).Count  + $noVideoPub
$cntMissJoin = @($uJoin.Videos).Count + $noVideoJoin
$cntMissPlus = @($uPlus.Videos).Count + $noVideoPlus
$totalArchived = $cntPub + $cntJoin + $cntPlus
$totalMissing  = $cntMissPub + $cntMissJoin + $cntMissPlus

$noThumbPub   = @($archivedPub  | Where-Object { -not $_.HasThumbnail }).Count + @($uPub.Videos  | Where-Object { -not $_.HasThumbnail }).Count
$noThumbJoin  = @($archivedJoin | Where-Object { -not $_.HasThumbnail }).Count + @($uJoin.Videos | Where-Object { -not $_.HasThumbnail }).Count
$noThumbPlus  = @($archivedPlus | Where-Object { -not $_.HasThumbnail }).Count + @($uPlus.Videos | Where-Object { -not $_.HasThumbnail }).Count
$totalNoThumb = $noThumbPub + $noThumbJoin + $noThumbPlus

$noDatePub   = @($archivedPub  | Where-Object { -not $_.HasThumbnail -and (Test-NeedsDate $_.Date) }).Count + @($uPub.Videos  | Where-Object { -not $_.HasThumbnail -and (Test-NeedsDate $_.Date) }).Count
$noDateJoin  = @($archivedJoin | Where-Object { -not $_.HasThumbnail -and (Test-NeedsDate $_.Date) }).Count + @($uJoin.Videos | Where-Object { -not $_.HasThumbnail -and (Test-NeedsDate $_.Date) }).Count
$noDatePlus  = @($archivedPlus | Where-Object { -not $_.HasThumbnail -and (Test-NeedsDate $_.Date) }).Count + @($uPlus.Videos | Where-Object { -not $_.HasThumbnail -and (Test-NeedsDate $_.Date) }).Count
$totalNoDate = $noDatePub + $noDateJoin + $noDatePlus

Write-Host "Archived    public:$cntPub  join:$cntJoin  plus:$cntPlus" -ForegroundColor Green
if ($totalNoThumb -gt 0) { Write-Host "No thumbnail: $totalNoThumb ($noThumbPub public, $noThumbJoin join, $noThumbPlus plus)" -ForegroundColor DarkYellow }
if ($totalNoDate -gt 0)  { Write-Host "No date:      $totalNoDate ($noDatePub public, $noDateJoin join, $noDatePlus plus)" -ForegroundColor DarkYellow }
$totalNoVideo = $noVideoPub + $noVideoJoin + $noVideoPlus
if ($totalNoVideo -gt 0) { Write-Host "No video:     $totalNoVideo ($noVideoPub public, $noVideoJoin join, $noVideoPlus plus) [no-video] markers" -ForegroundColor DarkYellow }
Write-Host "Total: $($totalArchived+$totalMissing)  ($totalArchived archived, $totalMissing not in archive, $totalNoThumb need thumbnails)" -ForegroundColor Cyan

$allVideos = @($archivedPub) + @($archivedJoin) + @($archivedPlus) +
             @($uPub.Videos)  + @($uJoin.Videos)  + @($uPlus.Videos) | Sort-Object { if ($_.Date) { $_.Date } else { '9999-12-31' } }, Title

$localVidPub  = Count-LocalVideoFiles $videosPublic
$localVidJoin = Count-LocalVideoFiles $videosJoin
$localVidPlus = Count-LocalVideoFiles $videosPlus
Write-Host "Local videos on disk: public:$localVidPub  join:$localVidJoin  plus:$localVidPlus  (optional; HTML uses conventional paths either way)" -ForegroundColor DarkCyan

function Get-PageNavHtml($active) {
    $items = @(
        @{ key = 'gallery';  href = 'Gallery.html';       icon = '&#128444;'; text = 'Gallery' }
        @{ key = 'calendar'; href = 'Calendar.html';      icon = '&#128197;'; text = 'Calendar' }
        @{ key = 'list';     href = 'List.html';           icon = '&#128196;'; text = 'Video list' }
        @{ key = 'gaps';     href = 'Missing-Videos.html'; icon = '&#10067;';  text = 'Archive Gaps' }
    )
    $lines = @('<nav class="page-nav">')
    foreach ($item in $items) {
        $cls = if ($item.key -eq $active) { 'page-nav-link active' } else { 'page-nav-link' }
        $lines += "    <a class=""$cls"" href=""$($item.href)"">$($item.icon) $($item.text)</a>"
    }
    $lines += '</nav>'
    $lines -join "`n"
}

$pageNavCss = @"
        .page-nav { position: fixed; top: 14px; left: 18px; z-index: 1000; display: flex; flex-direction: column; gap: 6px; }
        .page-nav-link { display: block; background: var(--toggle-bg); border: 1px solid var(--toggle-border); color: var(--toggle-text); font-size: 12px; padding: 6px 11px; border-radius: 6px; text-decoration: none; line-height: 1.7; white-space: nowrap; transition: background 0.15s, border-color 0.15s, color 0.15s; }
        .page-nav-link:hover, .page-nav-link.active { background: #eafb53; border-color: #eafb53; color: #111; }
"@

$stickyHeaderCss = @"
        .page-header { position: sticky; top: 0; z-index: 900; background: var(--bg); border-bottom: 1px solid var(--card-border, var(--border, #363a43)); padding: 12px 140px 14px 150px; margin: 0 0 18px; box-sizing: border-box; }
        .page-header h1 { margin: 4px 0 4px; font-size: 24px; }
        .page-header .total-count { margin-bottom: 2px; }
        .page-header .gap-count { margin-bottom: 6px; }
        .page-header .reddit-link { margin-bottom: 8px; }
        .page-header .mode-wrap { margin-bottom: 10px; }
        .page-header .controls { margin-bottom: 6px; }
        .page-header .year-nav { margin: 0 0 8px; }
        .page-header .legend { margin-bottom: 8px; }
        .page-header .section-wrap { margin-bottom: 10px; }
        .page-header .search-count { margin-top: 0; margin-bottom: 0; min-height: 16px; }
        .year-month, .month-header { scroll-margin-top: 180px; }
        .year-nav { display: flex; flex-wrap: wrap; gap: 6px; justify-content: center; }
        .year-btn { padding: 4px 13px; background: var(--year-bg, var(--panel, #272a30)); border: 1px solid var(--input-border, var(--border, #363a43)); color: var(--text); border-radius: 6px; cursor: pointer; font-size: 13px; font-family: inherit; transition: border-color 0.15s, color 0.15s; }
        .year-btn:hover { border-color: var(--accent); color: var(--accent); }
"@

$videoPlayerCss = @"
        .thumb-wrap { position: relative; display: block; overflow: hidden; border-radius: 5px; }
        .thumb-wrap > a.thumb-link { display: block; overflow: hidden; border-radius: 5px; }
        .thumb-wrap.playable { cursor: pointer; }
        .video .ext-link-btn, .video .fav-btn { position: absolute; bottom: 8px; z-index: 2; width: 34px; height: 34px; border: none; border-radius: 50%; background: rgba(0,0,0,0.72); color: #eafb53; text-decoration: none; cursor: pointer; display: flex; align-items: center; justify-content: center; padding: 0; box-shadow: 0 2px 10px rgba(0,0,0,0.35); transition: transform 0.15s, background 0.15s, color 0.15s; }
        .video .ext-link-btn { right: 8px; }
        .video .fav-btn { left: 8px; }
        .video .ext-link-btn svg, .video .fav-btn svg { width: 16px; height: 16px; display: block; flex-shrink: 0; }
        .video .ext-link-btn:hover, .video .fav-btn:hover { transform: scale(1.08); background: #eafb53; color: #111; }
        .video .fav-btn.is-fav { color: #ff6b8a; }
        .video .fav-btn.is-fav:hover { background: #ff6b8a; color: #111; }
        [data-theme="light"] .video .ext-link-btn, [data-theme="light"] .video .fav-btn { background: rgba(29,31,35,0.85); color: #eafb53; }
        [data-theme="light"] .video .fav-btn.is-fav { color: #ff6b8a; }
        #video-modal { display: none; position: fixed; inset: 0; z-index: 3000; background: rgba(0,0,0,0.82); align-items: center; justify-content: center; padding: 24px; }
        #video-modal.open { display: flex; }
        #video-modal .vm-panel { width: min(1100px, 96vw); background: #111; border: 1px solid #363a43; border-radius: 12px; overflow: hidden; box-shadow: 0 20px 60px rgba(0,0,0,0.55); }
        #video-modal .vm-bar { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 12px 16px; background: #1a1d22; border-bottom: 1px solid #2a2d34; }
        #video-modal .vm-title { font-size: 14px; font-weight: 600; color: #dde1e8; line-height: 1.35; min-width: 0; }
        #video-modal .vm-close { border: 1px solid #363a43; background: transparent; color: #c8cdd6; border-radius: 6px; padding: 6px 12px; cursor: pointer; font-family: inherit; font-size: 13px; }
        #video-modal .vm-close:hover { border-color: #eafb53; color: #eafb53; }
        #video-modal video { width: 100%; max-height: min(78vh, 720px); background: #000; display: block; }
        #video-modal .vm-error { display: none; padding: 28px 22px 32px; color: #c8cdd6; font-size: 14px; line-height: 1.55; }
        #video-modal .vm-error.show { display: block; }
        #video-modal .vm-error .vm-err-title { font-size: 15px; font-weight: 600; color: #f0f2f5; margin: 0 0 12px; }
        #video-modal .vm-error .vm-err-label { font-size: 12px; color: #8a919e; margin: 14px 0 6px; text-transform: uppercase; letter-spacing: 0.04em; font-weight: 600; }
        #video-modal .vm-error .vm-err-row { display: flex; align-items: stretch; gap: 8px; }
        #video-modal .vm-error .vm-err-row code { flex: 1; min-width: 0; }
        #video-modal .vm-error .vm-copy-btn { flex-shrink: 0; align-self: stretch; border: 1px solid #363a43; background: #1a1d22; color: #c8cdd6; border-radius: 6px; padding: 0 14px; cursor: pointer; font-family: inherit; font-size: 12px; font-weight: 600; transition: border-color 0.15s, color 0.15s, background 0.15s; }
        #video-modal .vm-error .vm-copy-btn:hover { border-color: #eafb53; color: #eafb53; }
        #video-modal .vm-error .vm-copy-btn.copied { border-color: #eafb53; color: #eafb53; }
        #video-modal .vm-error code { display: block; font-size: 13px; color: #eafb53; word-break: break-word; background: #1a1d22; border: 1px solid #363a43; border-radius: 6px; padding: 10px 12px; }
        #video-modal .vm-error ul { margin: 8px 0 0; padding-left: 18px; color: #a8b0bc; font-size: 13px; }
        #video-modal .vm-error li { margin: 4px 0; }
        #video-modal .vm-error .vm-err-note { margin-top: 14px; font-size: 13px; color: #8a919e; }
"@

$videoPlayerJs = @'
function openLocalVideo(btnOrPath, title) {
    var path = typeof btnOrPath === 'string' ? btnOrPath : (btnOrPath && btnOrPath.getAttribute('data-local'));
    var t = title || (btnOrPath && btnOrPath.getAttribute && btnOrPath.getAttribute('data-title')) || 'Local video';
    if (!path) return;
    if (typeof event !== 'undefined' && event) { event.preventDefault(); event.stopPropagation(); }
    var modal = document.getElementById('video-modal');
    var video = document.getElementById('video-player');
    var err = document.getElementById('video-modal-error');
    var titleEl = document.getElementById('video-modal-title');
    if (!modal || !video) return;
    titleEl.textContent = t;
    err.classList.remove('show');
    err.innerHTML = '';
    video.style.display = '';
    video.removeAttribute('src');
    video.load();
    var exts = ['.mp4', '.webm', '.mov', '.m4v'];
    var base = path.replace(/\.(mp4|webm|mov|m4v|mkv)$/i, '');
    var idx = 0;
    function decodePath(p) {
        try { return decodeURIComponent(p); } catch (e) { return p; }
    }
    function escHtml(s) {
        return String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
    }
    function showMissingError() {
        video.style.display = 'none';
        var rel = decodePath(base.replace(/^\.\.\//, '')) + '.mp4';
        var slash = rel.lastIndexOf('/');
        var folder = slash >= 0 ? ('Storror Archive/' + rel.slice(0, slash)) : 'Storror Archive/Videos';
        var fileName = slash >= 0 ? rel.slice(slash + 1) : rel;
        err.innerHTML =
            '<p class="vm-err-title">Video file not found. Drop a matching file into the Videos folder:</p>' +
            '<div class="vm-err-label">Put it here</div>' +
            '<code>' + escHtml(folder) + '</code>' +
            '<div class="vm-err-label">Exact file name required</div>' +
            '<div class="vm-err-row"><code id="vm-expected-name">' + escHtml(fileName) + '</code>' +
            '<button type="button" class="vm-copy-btn" id="vm-copy-name">Copy</button></div>' +
            '<ul>' +
            '<li>The name must match the thumbnail image <strong>exactly</strong> (same date, title, and YouTube ID in [brackets]).</li>' +
            '<li>Also accepted: <strong>.webm</strong>, <strong>.mov</strong>, or <strong>.m4v</strong> with that same name.</li>' +
            '</ul>' +
            '<p class="vm-err-note">For help, please find us at <a href="https://www.reddit.com/r/StorrorArchive" target="_blank" rel="noopener" style="color:#ff4500;text-decoration:none;font-weight:600;">r/StorrorArchive</a> or join the Discord at <a href="https://discord.gg/MbRSWyjmCZ" target="_blank" rel="noopener" style="color:#eafb53;">https://discord.gg/MbRSWyjmCZ</a></p>';
        err.classList.add('show');
        var copyBtn = document.getElementById('vm-copy-name');
        if (copyBtn) {
            copyBtn.onclick = function(e) {
                e.stopPropagation();
                var copyText = fileName.replace(/\.(mp4|webm|mov|m4v|mkv)$/i, '');
                function done() {
                    copyBtn.textContent = 'Copied!';
                    copyBtn.classList.add('copied');
                    setTimeout(function() {
                        copyBtn.textContent = 'Copy';
                        copyBtn.classList.remove('copied');
                    }, 1600);
                }
                function fallback() {
                    var ta = document.createElement('textarea');
                    ta.value = copyText;
                    ta.style.position = 'fixed';
                    ta.style.left = '-9999px';
                    document.body.appendChild(ta);
                    ta.select();
                    try { document.execCommand('copy'); done(); } catch (err2) {}
                    document.body.removeChild(ta);
                }
                if (navigator.clipboard && navigator.clipboard.writeText) {
                    navigator.clipboard.writeText(copyText).then(done).catch(fallback);
                } else {
                    fallback();
                }
            };
        }
    }
    function tryNext() {
        if (idx >= exts.length) {
            showMissingError();
            return;
        }
        var candidate = base + exts[idx++];
        video.onerror = tryNext;
        video.onloadeddata = function() { video.onerror = null; };
        video.src = candidate;
        video.play().catch(function(){});
    }
    modal.classList.add('open');
    tryNext();
}
function closeLocalVideo() {
    var modal = document.getElementById('video-modal');
    var video = document.getElementById('video-player');
    if (video) { video.pause(); video.removeAttribute('src'); video.load(); }
    if (modal) modal.classList.remove('open');
}
document.addEventListener('keydown', function(e) {
    if (e.key === 'Escape') closeLocalVideo();
});
'@

$videoModalHtml = @"
<div id="video-modal" onclick="if(event.target===this)closeLocalVideo()">
    <div class="vm-panel">
        <div class="vm-bar">
            <div class="vm-title" id="video-modal-title">Local video</div>
            <button type="button" class="vm-close" onclick="closeLocalVideo()">Close</button>
        </div>
        <video id="video-player" controls playsinline></video>
        <div class="vm-error" id="video-modal-error"></div>
    </div>
</div>
"@

$helpCss = @"
        .help-toggle { position: fixed; top: 122px; right: 18px; background: var(--toggle-bg, var(--badge-bg, #272a30)); border: 1px solid var(--toggle-border, var(--badge-border, #363a43)); color: var(--toggle-text, var(--badge-text, #c8cdd6)); font-size: 12px; font-family: inherit; padding: 6px 11px; border-radius: 6px; z-index: 1000; cursor: pointer; line-height: 1.7; transition: background 0.2s, border-color 0.2s, color 0.2s; }
        .help-toggle:hover { border-color: var(--accent, #eafb53); }
        #help-modal { display: none; position: fixed; inset: 0; z-index: 3100; background: rgba(0,0,0,0.82); align-items: center; justify-content: center; padding: 24px; }
        #help-modal.open { display: flex; }
        #help-modal .hm-panel { width: min(640px, 96vw); max-height: min(86vh, 820px); background: #111; border: 1px solid #363a43; border-radius: 12px; overflow: hidden; box-shadow: 0 20px 60px rgba(0,0,0,0.55); display: flex; flex-direction: column; }
        #help-modal .hm-bar { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 12px 16px; background: #1a1d22; border-bottom: 1px solid #2a2d34; flex-shrink: 0; }
        #help-modal .hm-title { font-size: 14px; font-weight: 600; color: #dde1e8; }
        #help-modal .hm-close { border: 1px solid #363a43; background: transparent; color: #c8cdd6; border-radius: 6px; padding: 6px 12px; cursor: pointer; font-family: inherit; font-size: 13px; }
        #help-modal .hm-close:hover { border-color: #eafb53; color: #eafb53; }
        #help-modal .hm-body { padding: 22px 22px 28px; overflow-y: auto; color: #c8cdd6; font-size: 14px; line-height: 1.55; }
        #help-modal .hm-body h2 { font-size: 13px; font-weight: 700; letter-spacing: 0.04em; text-transform: uppercase; color: #8a919e; margin: 20px 0 8px; }
        #help-modal .hm-body h2:first-child { margin-top: 0; }
        #help-modal .hm-body p { margin: 0 0 10px; }
        #help-modal .hm-body ul { margin: 0 0 10px; padding-left: 18px; }
        #help-modal .hm-body li { margin: 5px 0; }
        #help-modal .hm-body a { color: #eafb53; text-decoration: none; font-weight: 600; }
        #help-modal .hm-body a:hover { text-decoration: underline; }
        #help-modal .hm-body a.reddit { color: #ff4500; }
        #help-modal .hm-body code { font-size: 12px; color: #eafb53; background: #1a1d22; border: 1px solid #363a43; border-radius: 4px; padding: 1px 6px; }
"@

$helpBtnHtml = '<button type="button" class="help-toggle" id="help-toggle" onclick="openHelp()">Help</button>'

$helpModalHtml = @"
<div id="help-modal" onclick="if(event.target===this)closeHelp()">
    <div class="hm-panel">
        <div class="hm-bar">
            <div class="hm-title">Storror Archive Help</div>
            <button type="button" class="hm-close" onclick="closeHelp()">Close</button>
        </div>
        <div class="hm-body">
            <h2>Overview</h2>
            <p>Storror Archive is an offline catalogue of Storror videos. You can browse by thumbnail, upload date, or plain text list. You can play local video files in your browser when you have them.</p>

            <h2>Pages</h2>
            <ul>
                <li><strong>Gallery</strong> - Browse every video by thumbnail. Click a thumbnail to play the video in your browser when you have the local file. Use the link icon in the bottom right corner of each thumbnail to open the original YouTube link. Use the heart icon in the bottom left to favourite a video (saved in this browser). Use Show favourites to list only favourites. You can filter by Public, Join, or Storror+. Use the year buttons to jump forward and backwards in time, or use the real time search box to find what you are looking for.</li>
                <li><strong>Calendar</strong> - See the Storror uploads on a weekly calendar. Hover a day for thumbnails. Link mode opens the online page, View mode plays the local file instead.</li>
                <li><strong>Video list</strong> - A simple list of archived videos, with copy-to-clipboard.</li>
                <li><strong>Archive Gaps</strong> - Videos not in the archive yet, or archived items still missing thumbnails / dates.</li>
            </ul>

            <h2>Playing local videos</h2>
            <p>Put video files in the matching folder:</p>
            <ul>
                <li><code>Storror Archive/Videos/Public</code></li>
                <li><code>Storror Archive/Videos/Join</code></li>
                <li><code>Storror Archive/Videos/Storror+</code></li>
            </ul>
            <p>The file name must match the thumbnail image <strong>exactly</strong> (same date, title, and YouTube ID in [brackets]). Only the ending changes &mdash; use <code>.mp4</code> (preferred), or <code>.webm</code> / <code>.mov</code> / <code>.m4v</code>.</p>
            <p>Tip: copy the thumbnail filename and change <code>.jpg</code> / <code>.png</code> to <code>.mp4</code>.</p>

            <h2>Community</h2>
            <p>For help, find us on <a class="reddit" href="https://www.reddit.com/r/StorrorArchive" target="_blank" rel="noopener">r/StorrorArchive</a> or join the Discord at <a href="https://discord.gg/MbRSWyjmCZ" target="_blank" rel="noopener">https://discord.gg/MbRSWyjmCZ</a>.</p>
        </div>
    </div>
</div>
"@

$helpModalJs = @'
function openHelp() {
    var modal = document.getElementById('help-modal');
    if (modal) modal.classList.add('open');
}
function closeHelp() {
    var modal = document.getElementById('help-modal');
    if (modal) modal.classList.remove('open');
}
document.addEventListener('keydown', function(e) {
    if (e.key === 'Escape') closeHelp();
});
'@

# =============================================================
# GALLERY.HTML
# =============================================================

$filterMissStyle    = if ($totalMissing -eq 0) { ' style="display:none"' } else { '' }

# Build initial count lines for "all" mode (JS will update dynamically)
$initMainParts = @()
if ($cntPub  + $cntMissPub  -gt 0) { $initMainParts += "$cntPub public" }
if ($cntJoin + $cntMissJoin -gt 0) { $initMainParts += "$cntJoin join" }
if ($cntPlus + $cntMissPlus -gt 0) { $initMainParts += "$cntPlus storror+" }
$initMainCount = if ($initMainParts.Count -gt 0) { $initMainParts -join ' &bull; ' } else { '0 videos' }

$initGapParts = @()
if ($totalNoThumb -gt 0) { $initGapParts += "$totalNoThumb need thumbnails" }
if ($totalNoDate -gt 0)  { $initGapParts += "$totalNoDate need date" }
if ($totalMissing -gt 0) { $initGapParts += "$totalMissing not archived" }
$initGapCount = $initGapParts -join ' &bull; '
$initGapStyle = if ($initGapParts.Count -eq 0) { ' style="display:none"' } else { '' }

$galleryHtml = @"
<!DOCTYPE html>
<html>
<head>
    <title>Storror Gallery</title>
    <script>
    (function(){
        var t=localStorage.getItem('theme'), m=localStorage.getItem('contentMode')||'all';
        if(t==='light') document.documentElement.setAttribute('data-theme','light');
        document.documentElement.setAttribute('data-mode',m);
    })();
    </script>
    <style>
        *, *::before, *::after { box-sizing: border-box; }
        :root {
            --bg: #1d1f23; --card-bg: #272a30; --card-border: #363a43;
            --text: #c8cdd6; --text-strong: #dde1e8; --text-muted: #5a6070;
            --h1-color: #f0f0f0;
            --badge-bg: #272a30; --badge-border: #363a43; --badge-text: #ccc; --badge-date: #555;
            --input-bg: #272a30; --input-border: #363a43; --input-text: #e0e0e0; --placeholder: #555b6a;
            --year-bg: #272a30; --year-text: #ccc;
            --shadow: rgba(0,0,0,0.4); --toggle-bg: #272a30; --toggle-border: #363a43; --toggle-text: #c8cdd6;
            --accent: #eafb53; --accent-text: #111;
            --join-badge-bg: #1a2a4a; --join-badge-text: #7aa5ff;
            --plus-badge-bg: #2e1d00; --plus-badge-text: #f5c842;
        }
        [data-mode="join"] { --accent: #7aa5ff; --accent-text: #0a1530; }
        [data-mode="plus"] { --accent: #f5c842; --accent-text: #1a0e00; }
        [data-theme="light"] {
            --bg: #f2f3f5; --card-bg: #ffffff; --card-border: #dde1e8;
            --text: #3a3f4a; --text-strong: #1d1f23; --text-muted: #8a919e;
            --h1-color: #1d1f23;
            --badge-bg: #ffffff; --badge-border: #dde1e8; --badge-text: #444; --badge-date: #999;
            --input-bg: #ffffff; --input-border: #dde1e8; --input-text: #1d1f23; --placeholder: #aab0bc;
            --year-bg: #ffffff; --year-text: #2a2d34;
            --shadow: rgba(0,0,0,0.1); --toggle-bg: #ffffff; --toggle-border: #dde1e8; --toggle-text: #3a3f4a;
            --join-badge-bg: #dce8ff; --join-badge-text: #1a4acc;
            --plus-badge-bg: #fff0cc; --plus-badge-text: #7a4a00;
        }
        [data-theme="light"][data-mode="join"] { --accent: #3a6eee; --accent-text: #fff; }
        [data-theme="light"][data-mode="plus"] { --accent: #c47800; --accent-text: #fff; }
        html { transition: background 0.2s, color 0.2s; }
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', system-ui, sans-serif; margin: 0; padding: 20px 24px 60px; background: var(--bg); color: var(--text); min-height: 100vh; transition: background 0.2s, color 0.2s; }
        h1 { text-align: center; margin: 28px 0 6px; font-size: 28px; font-weight: 700; letter-spacing: -0.5px; color: var(--h1-color); }
        h1 .accent { color: var(--accent); }
        [data-theme="light"] h1 .accent { background: #1d1f23; color: var(--accent); padding: 2px 12px 3px; border-radius: 6px; display: inline-block; vertical-align: baseline; }
        .theme-toggle { position: fixed; top: 68px; right: 18px; background: var(--toggle-bg); border: 1px solid var(--toggle-border); color: var(--toggle-text); font-size: 12px; font-family: inherit; padding: 6px 11px; border-radius: 6px; z-index: 1000; cursor: pointer; transition: background 0.2s, border-color 0.2s, color 0.2s; line-height: 1.7; }
        .theme-toggle:hover { border-color: var(--accent); }
$pageNavCss
$stickyHeaderCss
$videoPlayerCss
$helpCss
        .version-badge { position: fixed; top: 14px; right: 18px; background: var(--badge-bg); border: 1px solid var(--badge-border); color: var(--badge-text); font-size: 12px; padding: 6px 11px; border-radius: 6px; z-index: 1000; line-height: 1.7; text-align: right; font-variant-numeric: tabular-nums; transition: background 0.2s, border-color 0.2s; }
        .version-badge span { display: block; color: var(--badge-date); font-size: 11px; }
        .total-count { text-align: center; font-size: 14px; color: var(--text-muted); margin-bottom: 2px; }
        .gap-count { text-align: center; font-size: 13px; color: var(--text-muted); margin-bottom: 10px; opacity: 0.9; }
        .reddit-link { text-align: center; margin-bottom: 14px; font-size: 13px; }
        .reddit-link a { color: #ff4500; text-decoration: none; font-weight: 600; opacity: 0.85; transition: opacity 0.15s; }
        .reddit-link a:hover { opacity: 1; }
        .mode-wrap { display: flex; justify-content: center; margin: 0 0 16px; }
        .mode-toggle { display: inline-flex; background: var(--input-bg); border: 1px solid var(--input-border); border-radius: 9px; overflow: hidden; }
        .mode-btn { padding: 9px 20px; border: none; border-right: 1px solid var(--input-border); background: transparent; color: var(--text-muted); cursor: pointer; font-size: 13px; font-weight: 600; font-family: inherit; transition: background 0.15s, color 0.15s; white-space: nowrap; }
        .mode-btn:last-child { border-right: none; }
        .mode-btn.active { background: var(--accent); color: var(--accent-text); }
        .mode-btn:hover:not(.active) { color: var(--accent); }
        .controls { text-align: center; margin: 0 0 8px; display: flex; justify-content: center; align-items: center; gap: 10px; flex-wrap: wrap; }
        input { padding: 10px 14px; width: 340px; font-size: 15px; background: var(--input-bg); border: 1px solid var(--input-border); border-radius: 7px; color: var(--input-text); outline: none; transition: border-color 0.2s, box-shadow 0.2s, background 0.2s; }
        input::placeholder { color: var(--placeholder); }
        input:focus { border-color: var(--accent); }
        [data-mode="public"] input:focus, [data-mode="all"] input:focus { box-shadow: 0 0 0 3px rgba(234,251,83,0.12); }
        [data-mode="join"]   input:focus { box-shadow: 0 0 0 3px rgba(122,165,255,0.15); }
        [data-mode="plus"]   input:focus { box-shadow: 0 0 0 3px rgba(245,200,66,0.15); }
        .sort-btn { padding: 10px 18px; font-size: 14px; font-weight: 600; cursor: pointer; border: none; background: var(--accent); color: var(--accent-text); border-radius: 7px; font-family: inherit; transition: filter 0.15s, transform 0.1s; letter-spacing: 0.01em; }
        .sort-btn:hover { filter: brightness(1.08); transform: translateY(-1px); }
        .sort-btn:active { transform: translateY(0); }
        .filter-btn { padding: 10px 18px; font-size: 14px; font-weight: 600; cursor: pointer; border: 1px solid var(--input-border); background: var(--toggle-bg); color: var(--toggle-text); border-radius: 7px; font-family: inherit; transition: border-color 0.15s, color 0.15s, transform 0.1s; }
        .filter-btn:hover { border-color: #e74c3c; transform: translateY(-1px); }
        .filter-btn.active { border-color: #e74c3c; color: #e74c3c; }
        .filter-btn.fav-filter:hover { border-color: #ff6b8a; }
        .filter-btn.fav-filter.active { border-color: #ff6b8a; color: #ff6b8a; }
        .fav-empty { display: none; text-align: center; padding: 72px 28px 96px; font-size: 20px; font-weight: 600; color: var(--text-muted); line-height: 1.55; max-width: 540px; margin: 48px auto 0; }
        .fav-empty.show { display: block; }
        .search-count { text-align: center; font-size: 13px; color: var(--text-muted); margin-top: -6px; margin-bottom: 10px; min-height: 20px; }
        .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); gap: 16px; }
        .video { background: var(--card-bg); border: 1px solid var(--card-border); border-top: 3px solid var(--card-border); padding: 10px; border-radius: 8px; text-align: center; transition: border-top-color 0.2s, transform 0.2s, box-shadow 0.2s, background 0.2s; cursor: default; }
        .video:hover { border-top-color: var(--accent); transform: translateY(-3px); box-shadow: 0 8px 28px var(--shadow); }
        [data-mode="all"] .video[data-type="join"] { border-top-color: rgba(122,165,255,0.28); }
        [data-mode="all"] .video[data-type="plus"] { border-top-color: rgba(245,200,66,0.28); }
        [data-mode="all"] .video[data-type="public"]:hover { border-top-color: #eafb53; }
        [data-mode="all"] .video[data-type="join"]:hover   { border-top-color: #7aa5ff; }
        [data-mode="all"] .video[data-type="plus"]:hover   { border-top-color: #f5c842; }
        .video.missing { border-top: 3px solid #7a2020; }
        .video.missing:hover { border-top-color: #e74c3c; }
        .video.no-thumb { border-top: 3px solid #6a4a10; }
        .video.no-thumb:hover { border-top-color: #e8a020; }
        .video a.thumb-link { display: block; overflow: hidden; border-radius: 5px; }
        .video img { width: 100%; height: auto; border-radius: 5px; max-height: 158px; object-fit: cover; display: block; transition: transform 0.3s ease; }
        .video:hover img { transform: scale(1.03); }
        .info { margin-top: 9px; }
        .info strong { font-size: 13px; font-weight: 500; color: var(--text-strong); line-height: 1.4; display: block; }
        .date { color: var(--text-muted); font-size: 12px; margin-top: 3px; display: block; font-variant-numeric: tabular-nums; }
        .missing-badge { display: inline-block; background: #7a2020; color: #ffaaaa; font-size: 10px; font-weight: 700; padding: 2px 7px; border-radius: 4px; margin-top: 5px; letter-spacing: 0.06em; text-transform: uppercase; }
        .no-thumb-badge { display: inline-block; background: #4a3410; color: #f0c060; font-size: 10px; font-weight: 700; padding: 2px 7px; border-radius: 4px; margin-top: 5px; letter-spacing: 0.06em; text-transform: uppercase; }
        [data-theme="light"] .no-thumb-badge { background: #fff3cd; color: #856404; }
        .type-badge { display: none; font-size: 10px; font-weight: 700; padding: 2px 7px; border-radius: 4px; margin-top: 5px; margin-left: 4px; letter-spacing: 0.06em; text-transform: uppercase; vertical-align: top; }
        [data-mode="all"] .type-badge { display: inline-block; }
        .join-badge { background: var(--join-badge-bg); color: var(--join-badge-text); }
        .plus-badge { background: var(--plus-badge-bg); color: var(--plus-badge-text); }
        .year-month { background: var(--year-bg); border-left: 3px solid var(--accent); color: var(--year-text); padding: 10px 16px; margin: 36px 0 14px; border-radius: 0 6px 6px 0; font-weight: 600; font-size: 15px; letter-spacing: 0.03em; transition: background 0.2s, color 0.2s; }
    </style>
</head>
<body>
    <div class="version-badge">$version<span>$currentDate</span></div>
    <button class="theme-toggle" id="theme-toggle" onclick="toggleTheme()">&#9728; Light</button>
$helpBtnHtml
$(Get-PageNavHtml 'gallery')
    <header class="page-header">
    <h1>Storror <span class="accent">Gallery</span></h1>
    <p class="total-count" id="count-display">$initMainCount</p>
    <p class="gap-count" id="gap-count-display"$initGapStyle>$initGapCount</p>
    <p class="reddit-link"><a href="https://www.reddit.com/r/StorrorArchive" target="_blank">r/StorrorArchive</a></p>
    <div class="mode-wrap">
        <div class="mode-toggle">
            <button class="mode-btn" data-mode="all"    onclick="switchMode('all')">All</button>
            <button class="mode-btn" data-mode="public" onclick="switchMode('public')">Public</button>
            <button class="mode-btn" data-mode="join"   onclick="switchMode('join')">Join</button>
            <button class="mode-btn" data-mode="plus"   onclick="switchMode('plus')">Storror+</button>
        </div>
    </div>
    <div id="year-nav" class="year-nav"></div>
    <div class="controls">
        <input type="text" id="search" placeholder="Search video titles..." onkeyup="filterVideos()">
        <button class="sort-btn" id="sort-btn" onclick="toggleSort()">Show newest first</button>
        <button class="filter-btn" id="filter-missing-btn" onclick="setGapFilter('missing')"$filterMissStyle>Show not archived</button>
        <button class="filter-btn fav-filter" id="filter-fav-btn" onclick="setGapFilter('fav')">Show favourites</button>
    </div>
    <p class="search-count" id="search-count"></p>
    </header>
    <div id="content">
    <div class="fav-empty" id="fav-empty">No favourites found! Click the heart icon on the video thumbnails to add some!</div>
"@

$grouped = $allVideos | Group-Object YearMonth | Sort-Object Name

foreach ($group in $grouped) {
    $nM = ($group.Group | Where-Object { Test-NotInArchive $_ }).Count
    $nA = $group.Count - $nM
    $suffix = if ($nM -gt 0 -and $nA -gt 0) { "$nA archived, $nM missing" }
              elseif ($nM -gt 0)             { "$nM missing" }
              else                            { "$($group.Count) videos" }
    $ymLabel = if ($group.Name -eq 'unknown') { 'Unknown date' } else { $group.Name }
    $ymId = "ym-$($group.Name)"

    $galleryHtml += "<div class='year-month' id='$ymId'>$ymLabel ($suffix)</div>`n<div class='grid'>`n"

    foreach ($v in ($group.Group | Sort-Object Date, Title)) {
        $displayTitle = Get-VideoDisplayTitle $v
        $et         = EscHtml $displayTitle
        $favId      = EscHtml (Get-VideoFavId $v)
        $link       = if ($v.YoutubeUrl) { $v.YoutubeUrl } elseif ($v.StorrorPlusUrl) { $v.StorrorPlusUrl } elseif ($v.WaybackUrl) { $v.WaybackUrl } else { $null }
        $img        = "<img src='$(EscUrlAttr $v.ThumbPath)' alt='$et'>"
        $linkTitle  = if ($v.YoutubeUrl) { 'Open on YouTube' } elseif ($v.StorrorPlusUrl) { 'Open on Storror+' } elseif ($v.WaybackUrl) { 'Open on Wayback Machine' } else { 'Open link' }
        $favBtn     = "<button type='button' class='fav-btn' title='Favourite' aria-label='Favourite' onclick='toggleFavourite(event,this)'><svg viewBox='0 0 24 24' aria-hidden='true'><path fill='currentColor' d='M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z'/></svg></button>"
        if ((Test-InArchive $v) -and $v.LocalVideoPath) {
            $extBtn = if ($link) { "<a class='ext-link-btn' href='$link' target='_blank' rel='noopener' title='$linkTitle' onclick='event.stopPropagation()'><svg viewBox='0 0 24 24' aria-hidden='true'><path fill='currentColor' d='M14 3h7v7h-2V6.41l-9.29 9.3-1.42-1.42 9.3-9.29H14V3zM5 5h6v2H7v10h10v-4h2v6H5V5z'/></svg></a>" } else { '' }
            $imgW = "<div class='thumb-wrap playable' data-local='$(EscUrlAttr $v.LocalVideoPath)' data-title='$et' onclick='openLocalVideo(this)' title='Play local video'>$img$favBtn$extBtn</div>"
        } elseif ($link) {
            $imgW = "<div class='thumb-wrap'><a class='thumb-link' href='$link' target='_blank' rel='noopener'>$img</a>$favBtn</div>"
        } else {
            $imgW = "<div class='thumb-wrap'>$img$favBtn</div>"
        }
        $cls        = if (Test-NotInArchive $v) { " missing" } elseif (-not $v.HasThumbnail) { " no-thumb" } else { "" }
        $attr       = ""
        if (Test-NotInArchive $v) { $attr += ' data-missing="1"' }
        elseif (-not $v.HasThumbnail) { $attr += ' data-no-thumb="1"' }
        $badge      = if (Test-NotInArchive $v) { "<span class='missing-badge'>Not archived</span>" }
                      elseif (-not $v.HasThumbnail) { "<span class='no-thumb-badge'>Needs thumbnail</span>" }
                      else { "" }
        $typeBadge  = switch ($v.ContentType) {
            'join'  { "<span class='type-badge join-badge'>JOIN</span>" }
            'plus'  { "<span class='type-badge plus-badge'>STORROR+</span>" }
            default { "" }
        }

        $dateDisp   = if ($v.Date) { $v.Date } else { 'Date unknown' }
        $galleryHtml += @"
        <div class="video$cls" data-type="$($v.ContentType)" data-id="$favId"$attr>
            $imgW
            <div class="info">
                <strong>$et</strong>
                <span class="date">$dateDisp</span>
                $badge$typeBadge
            </div>
        </div>
"@
    }
    $galleryHtml += "</div>`n"
}

# Double-quoted block to embed PS count variables into JS
$galleryHtml += @"
    </div>
$videoModalHtml
$helpModalHtml
<script>
var COUNTS = {pub:$cntPub,join:$cntJoin,plus:$cntPlus,pubMiss:$cntMissPub,joinMiss:$cntMissJoin,plusMiss:$cntMissPlus,pubNT:$noThumbPub,joinNT:$noThumbJoin,plusNT:$noThumbPlus,pubND:$noDatePub,joinND:$noDateJoin,plusND:$noDatePlus};
var currentMode = localStorage.getItem('contentMode') || 'all';
var newestFirst = false, activeGapFilter = null;
"@

# Single-quoted block â€” pure JS, no PS interpolation
$galleryHtml += @'

function toggleTheme() {
    var el = document.documentElement, btn = document.getElementById('theme-toggle');
    var isLight = el.getAttribute('data-theme') === 'light';
    if (isLight) { el.removeAttribute('data-theme'); btn.textContent = '\u2600 Light'; localStorage.setItem('theme','dark'); }
    else { el.setAttribute('data-theme','light'); btn.textContent = '\u263e Dark'; localStorage.setItem('theme','light'); }
}

function switchMode(newMode) {
    if (newMode === currentMode) return;
    applyMode(newMode);
}

function applyMode(mode) {
    currentMode = mode;
    document.documentElement.setAttribute('data-mode', mode);
    localStorage.setItem('contentMode', mode);
    var btns = document.getElementsByClassName('mode-btn');
    for (var i = 0; i < btns.length; i++) {
        btns[i].classList.toggle('active', btns[i].getAttribute('data-mode') === mode);
    }
    updateCountDisplay();
    filterVideos();
}

function updateCountDisplay() {
    var mainEl = document.getElementById('count-display');
    var gapEl = document.getElementById('gap-count-display');
    if (!mainEl) return;
    var m = currentMode;
    var mainParts = [];
    var gapParts = [];
    if (m === 'all') {
        if (COUNTS.pub  + COUNTS.pubMiss  > 0) mainParts.push(COUNTS.pub  + ' public');
        if (COUNTS.join + COUNTS.joinMiss > 0) mainParts.push(COUNTS.join + ' join');
        if (COUNTS.plus + COUNTS.plusMiss > 0) mainParts.push(COUNTS.plus + ' storror+');
        var miss = COUNTS.pubMiss + COUNTS.joinMiss + COUNTS.plusMiss;
        var nthumb = COUNTS.pubNT + COUNTS.joinNT + COUNTS.plusNT;
        var ndate = COUNTS.pubND + COUNTS.joinND + COUNTS.plusND;
        if (nthumb > 0) gapParts.push(nthumb + ' need thumbnails');
        if (ndate > 0)  gapParts.push(ndate + ' need date');
        if (miss > 0)  gapParts.push(miss + ' not archived');
    } else if (m === 'public') {
        mainParts.push(COUNTS.pub + ' archived');
        if (COUNTS.pubNT) gapParts.push(COUNTS.pubNT + ' need thumbnails');
        if (COUNTS.pubND) gapParts.push(COUNTS.pubND + ' need date');
        if (COUNTS.pubMiss) gapParts.push(COUNTS.pubMiss + ' not archived');
    } else if (m === 'join') {
        mainParts.push(COUNTS.join + ' join archived');
        if (COUNTS.joinNT) gapParts.push(COUNTS.joinNT + ' need thumbnails');
        if (COUNTS.joinND) gapParts.push(COUNTS.joinND + ' need date');
        if (COUNTS.joinMiss) gapParts.push(COUNTS.joinMiss + ' not archived');
    } else if (m === 'plus') {
        mainParts.push(COUNTS.plus + ' storror+ archived');
        if (COUNTS.plusNT) gapParts.push(COUNTS.plusNT + ' need thumbnails');
        if (COUNTS.plusND) gapParts.push(COUNTS.plusND + ' need date');
        if (COUNTS.plusMiss) gapParts.push(COUNTS.plusMiss + ' not archived');
    }
    mainEl.innerHTML = mainParts.join(' &bull; ');
    if (gapEl) {
        if (gapParts.length > 0) {
            gapEl.innerHTML = gapParts.join(' &bull; ');
            gapEl.style.display = '';
        } else {
            gapEl.innerHTML = '';
            gapEl.style.display = 'none';
        }
    }
}

function toggleSort() {
    newestFirst = !newestFirst;
    document.getElementById('sort-btn').textContent = newestFirst ? 'Show oldest first' : 'Show newest first';
    var content = document.getElementById('content');
    var headers = Array.prototype.slice.call(content.getElementsByClassName('year-month'));
    var pairs = headers.map(function(h) { return [h, h.nextElementSibling]; });
    pairs.reverse().forEach(function(p) { content.appendChild(p[0]); content.appendChild(p[1]); });
}

function setGapFilter(type) {
    activeGapFilter = (activeGapFilter === type) ? null : type;
    syncGapFilterButtons();
    filterVideos();
}

function syncGapFilterButtons() {
    var missBtn = document.getElementById('filter-missing-btn');
    var favBtn = document.getElementById('filter-fav-btn');
    var missOn = activeGapFilter === 'missing';
    var favOn = activeGapFilter === 'fav';
    if (missBtn) {
        missBtn.classList.toggle('active', missOn);
        missBtn.textContent = missOn ? 'Show all videos' : 'Show not archived';
    }
    if (favBtn) {
        favBtn.classList.toggle('active', favOn);
        favBtn.textContent = favOn ? 'Show all' : 'Show favourites';
    }
}

var FAV_KEY = 'galleryFavourites';

function loadFavourites() {
    try {
        var raw = localStorage.getItem(FAV_KEY);
        var arr = raw ? JSON.parse(raw) : [];
        return Array.isArray(arr) ? arr : [];
    } catch (e) { return []; }
}

function saveFavourites(arr) {
    localStorage.setItem(FAV_KEY, JSON.stringify(arr));
}

function toggleFavourite(e, btn) {
    if (e) { e.preventDefault(); e.stopPropagation(); }
    var card = btn.closest ? btn.closest('.video') : null;
    if (!card) {
        card = btn.parentNode;
        while (card && (!card.classList || !card.classList.contains('video'))) card = card.parentNode;
    }
    if (!card) return;
    var id = card.getAttribute('data-id');
    if (!id) return;
    var favs = loadFavourites();
    var idx = favs.indexOf(id);
    if (idx === -1) favs.push(id);
    else favs.splice(idx, 1);
    saveFavourites(favs);
    var on = idx === -1;
    btn.classList.toggle('is-fav', on);
    btn.title = on ? 'Remove favourite' : 'Favourite';
    btn.setAttribute('aria-label', btn.title);
    if (activeGapFilter === 'fav') filterVideos();
}

function applyFavouriteStates() {
    var favs = loadFavourites();
    var set = {};
    for (var i = 0; i < favs.length; i++) set[favs[i]] = true;
    var videos = document.getElementsByClassName('video');
    for (var i = 0; i < videos.length; i++) {
        var v = videos[i];
        var id = v.getAttribute('data-id');
        var btn = v.querySelector('.fav-btn');
        if (!btn || !id) continue;
        var on = !!set[id];
        btn.classList.toggle('is-fav', on);
        btn.title = on ? 'Remove favourite' : 'Favourite';
        btn.setAttribute('aria-label', btn.title);
    }
}

function filterVideos() {
    var q = document.getElementById('search').value.toLowerCase();
    var count = 0;
    var favSet = null;
    if (activeGapFilter === 'fav') {
        favSet = {};
        var favs = loadFavourites();
        for (var fi = 0; fi < favs.length; fi++) favSet[favs[fi]] = true;
    }
    var videos = document.getElementsByClassName('video');
    for (var i = 0; i < videos.length; i++) {
        var v = videos[i];
        if (!v.querySelector('strong')) continue;
        var title = v.querySelector('strong').textContent.toLowerCase();
        var isMissing = v.classList.contains('missing') || v.hasAttribute('data-missing');
        var type = v.getAttribute('data-type') || 'public';
        var typeMatch = (currentMode === 'all') || (type === currentMode);
        var isFav = favSet ? !!favSet[v.getAttribute('data-id')] : false;
        var gapMatch = !activeGapFilter
            || (activeGapFilter === 'missing' && isMissing)
            || (activeGapFilter === 'fav' && isFav);
        var show = title.includes(q) && typeMatch && gapMatch;
        v.style.display = show ? '' : 'none';
        if (show) count++;
    }
    var grids = document.getElementsByClassName('grid');
    for (var i = 0; i < grids.length; i++) {
        var grid = grids[i];
        var vids = grid.getElementsByClassName('video');
        var vis = false;
        for (var j = 0; j < vids.length; j++) { if (vids[j].style.display !== 'none') { vis = true; break; } }
        grid.style.display = vis ? '' : 'none';
        var h = grid.previousElementSibling;
        if (h && h.classList.contains('year-month')) h.style.display = vis ? '' : 'none';
    }
    var el = document.getElementById('search-count');
    el.textContent = (!q && !activeGapFilter) ? '' : count === 0 ? 'No videos found' : count + ' video' + (count === 1 ? '' : 's') + ' found';
    var favEmpty = document.getElementById('fav-empty');
    if (favEmpty) {
        var noFavs = activeGapFilter === 'fav' && loadFavourites().length === 0;
        favEmpty.classList.toggle('show', noFavs);
    }
}

function buildYearNav() {
    var headers = document.querySelectorAll('#content .year-month[id]');
    var years = [], seenY = {};
    for (var hi = 0; hi < headers.length; hi++) {
        var id = headers[hi].id || '';
        if (id.indexOf('ym-') !== 0) continue;
        var y = id.slice(3, 7);
        if (!/^\d{4}$/.test(y)) continue;
        if (!seenY[y]) { seenY[y] = true; years.push(y); }
    }
    var nav = document.getElementById('year-nav');
    if (!nav) return;
    nav.innerHTML = '';
    for (var yi = 0; yi < years.length; yi++) {
        (function(yr) {
            var b = document.createElement('button');
            b.type = 'button';
            b.textContent = yr; b.className = 'year-btn';
            b.onclick = function() {
                var el = document.querySelector('#content [id^="ym-' + yr + '"]');
                if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
            };
            nav.appendChild(b);
        })(years[yi]);
    }
}

'@

$galleryHtml += $videoPlayerJs
$galleryHtml += $helpModalJs

$galleryHtml += @'

// Initialise on load
(function() {
    var btn = document.getElementById('theme-toggle');
    if (localStorage.getItem('theme') === 'light') btn.textContent = '\u263e Dark';
    buildYearNav();
    applyFavouriteStates();
    syncGapFilterButtons();
    applyMode(currentMode);
})();
</script>
</body>
</html>
'@

$galleryHtml | Out-File -Encoding UTF8 $galleryOutput
Write-Host "Gallery.html created!" -ForegroundColor Green

# =============================================================
# CALENDAR.HTML
# =============================================================

$dateToVideos = @{}
foreach ($v in $allVideos) {
    if (-not $v.Date -or $v.Date -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
    if (-not $dateToVideos.ContainsKey($v.Date)) {
        $dateToVideos[$v.Date] = [System.Collections.Generic.List[object]]::new()
    }
    $dateToVideos[$v.Date].Add($v)
}

$allDates = @($allVideos | Where-Object { $_.Date -match '^\d{4}-\d{2}-\d{2}$' } | Select-Object -ExpandProperty Date | Sort-Object -Unique)
$today    = (Get-Date).Date
$minDate  = try { [datetime]::ParseExact([string]($allDates | Select-Object -First 1), 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) } catch { [datetime]::new(2010,1,1) }
$lastDate = try { [datetime]::ParseExact([string]($allDates | Select-Object -Last  1), 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) } catch { $today }
$endDate  = $lastDate

$startDow = [int]$minDate.DayOfWeek
$startMon = $minDate.AddDays($(if ($startDow -eq 0) { -6 } else { 1 - $startDow }))
$endDow   = [int]$endDate.DayOfWeek
$endMon   = $endDate.AddDays($(if ($endDow -eq 0) { -6 } else { 1 - $endDow }))

$calRows = [System.Collections.Generic.List[string]]::new()
$curMon  = $startMon
$lastYM  = ""

while ($curMon -le $endMon) {
    $thu = $curMon.AddDays(3)
    $ym  = $thu.ToString('yyyy-MM')

    if ($ym -ne $lastYM) {
        $lastYM = $ym
        $monthLabel = $thu.ToString('MMMM yyyy', [System.Globalization.CultureInfo]::InvariantCulture)
        $calRows.Add("<tr><td colspan='9' class='month-header' id='ym-$ym'>$monthLabel</td></tr>")
    }

    $weekLabel = $curMon.ToString('yyyy-MM-dd')
    $row = "<tr><td class='week-label'>$weekLabel</td>"
    $weekTotal = 0

    for ($i = 0; $i -lt 7; $i++) {
        $day    = $curMon.AddDays($i)
        $ds     = $day.ToString('yyyy-MM-dd')
        $dayNum = $day.Day.ToString('D2')

        if ($dateToVideos.ContainsKey($ds)) {
            $vids = $dateToVideos[$ds]

            $nPub    = @($vids | Where-Object { (Test-InArchive $_) -and $_.HasThumbnail -and $_.ContentType -eq 'public' }).Count
            $nPubNT  = @($vids | Where-Object { (Test-InArchive $_) -and -not $_.HasThumbnail -and $_.ContentType -eq 'public' }).Count
            $nJoin   = @($vids | Where-Object { (Test-InArchive $_) -and $_.HasThumbnail -and $_.ContentType -eq 'join'   }).Count
            $nJoinNT = @($vids | Where-Object { (Test-InArchive $_) -and -not $_.HasThumbnail -and $_.ContentType -eq 'join'   }).Count
            $nPlus   = @($vids | Where-Object { (Test-InArchive $_) -and $_.HasThumbnail -and $_.ContentType -eq 'plus'   }).Count
            $nPlusNT = @($vids | Where-Object { (Test-InArchive $_) -and -not $_.HasThumbnail -and $_.ContentType -eq 'plus'   }).Count
            $nPubM   = @($vids | Where-Object { (Test-NotInArchive $_) -and $_.ContentType -eq 'public' }).Count
            $nJoinM  = @($vids | Where-Object { (Test-NotInArchive $_) -and $_.ContentType -eq 'join'   }).Count
            $nPlusM  = @($vids | Where-Object { (Test-NotInArchive $_) -and $_.ContentType -eq 'plus'   }).Count
            $cnt     = $nPub + $nPubNT + $nJoin + $nJoinNT + $nPlus + $nPlusNT + $nPubM + $nJoinM + $nPlusM
            $weekTotal += $cnt

            # Initial class for "all" mode
            $cls = if    ($nPlus -gt 0)   { 'has-plus' }
                   elseif ($nJoin -gt 0)   { 'has-join' }
                   elseif ($nPub  -gt 0)   { 'has-video' }
                   elseif ($nPlusNT -gt 0) { 'no-thumb-plus' }
                   elseif ($nJoinNT -gt 0) { 'no-thumb-join' }
                   elseif ($nPubNT  -gt 0) { 'no-thumb-video' }
                   elseif ($nPubM + $nJoinM + $nPlusM -gt 0) { 'missing-video' }
                   else { 'empty' }

            $badge = if ($cnt -gt 1) { "<span class='cbadge'>$cnt</span>" } else { "" }
            $row += "<td class='$cls' data-date='$ds' data-pub='$nPub' data-pubnt='$nPubNT' data-join='$nJoin' data-joinnt='$nJoinNT' data-plus='$nPlus' data-plusnt='$nPlusNT' data-pmiss='$nPubM' data-jmiss='$nJoinM' data-smiss='$nPlusM' onmouseenter='SP(event,this)' onmouseleave='SH()'>$dayNum$badge</td>"
        } else {
            $row += "<td class='empty'>$dayNum</td>"
        }
    }

    $wStr = if ($weekTotal -gt 0) { $weekTotal.ToString() } else { "" }
    $row += "<td class='week-total'>$wStr</td></tr>"
    $calRows.Add($row)
    $curMon = $curMon.AddDays(7)
}

$calBodyStr = $calRows -join "`n"
Write-Host "Built calendar: $($calRows.Count) rows" -ForegroundColor DarkGray

$calVideoList = @($allVideos | Select-Object `
    @{N='date';    E={$_.Date}},
    @{N='title';   E={$_.Title}},
    @{N='thumb';   E={(EscUrlPath $_.ThumbPath)}},
    @{N='yt';      E={if ($_.YoutubeUrl)     { $_.YoutubeUrl }     else { $null }}},
    @{N='wb';      E={if ($_.WaybackUrl)     { $_.WaybackUrl }     else { $null }}},
    @{N='sp';      E={if ($_.PSObject.Properties['StorrorPlusUrl'] -and $_.StorrorPlusUrl) { $_.StorrorPlusUrl } else { $null }}},
    @{N='local';   E={if ($_.LocalVideoPath) { EscUrlPath $_.LocalVideoPath } else { $null }}},
    @{N='archived';E={(Test-InArchive $_)}},
    @{N='hasThumb';E={[bool]$_.HasThumbnail}},
    @{N='type';    E={$_.ContentType}})

$calJson = if ($calVideoList.Count -eq 0) { '[]' } else { ConvertTo-Json -InputObject $calVideoList -Compress -Depth 3 }
$calJson = $calJson -replace '</script>','<\/script>'

# Build initial count lines for "all" mode
$calInitMainParts = @()
if ($cntPub  + $cntMissPub  -gt 0) { $calInitMainParts += "$cntPub public" }
if ($cntJoin + $cntMissJoin -gt 0) { $calInitMainParts += "$cntJoin join" }
if ($cntPlus + $cntMissPlus -gt 0) { $calInitMainParts += "$cntPlus storror+" }
$calInitMainCount = if ($calInitMainParts.Count -gt 0) { $calInitMainParts -join ' &bull; ' } else { '0 videos' }

$calInitGapParts = @()
if ($totalNoThumb -gt 0) { $calInitGapParts += "$totalNoThumb need thumbnails" }
if ($totalNoDate -gt 0)  { $calInitGapParts += "$totalNoDate need date" }
if ($totalMissing -gt 0) { $calInitGapParts += "$totalMissing not archived" }
$calInitGapCount = $calInitGapParts -join ' &bull; '
$calInitGapStyle = if ($calInitGapParts.Count -eq 0) { ' style="display:none"' } else { '' }

$calPart1 = @"
<!DOCTYPE html>
<html>
<head>
    <title>Storror Upload Calendar</title>
    <script>
    (function(){
        var t=localStorage.getItem('theme'), m=localStorage.getItem('contentMode')||'all';
        if(t==='light') document.documentElement.setAttribute('data-theme','light');
        document.documentElement.setAttribute('data-mode',m);
    })();
    </script>
    <style>
        *, *::before, *::after { box-sizing: border-box; }
        :root {
            --bg: #1d1f23; --panel: #272a30; --border: #363a43;
            --text: #c8cdd6; --text-strong: #dde1e8; --text-muted: #5a6070;
            --h1: #f0f0f0; --accent: #eafb53; --accent-text: #111;
            --toggle-bg: #272a30; --toggle-border: #363a43; --toggle-text: #c8cdd6;
            --badge-bg: #272a30; --badge-border: #363a43; --badge-text: #ccc; --badge-date: #555;
            --shadow: rgba(0,0,0,0.5);
            --cell-empty: #1a1c20; --cell-empty-text: #3d4250;
            --cell-green: #1a3a1a; --cell-green-text: #a8e6a8;
            --cell-red:   #3a1a1a; --cell-red-text:   #e88888;
            --cell-mixed: #3d2460; --cell-mixed-text: #c9b8ff;
            --cell-nothumb: #2a2410; --cell-nothumb-text: #e8a020;
            --cell-join:  #111a33; --cell-join-text:  #7aa5ff; --cell-join-border: #2a3a6a;
            --cell-plus:  #c47800; --cell-plus-text:  #ffffff; --cell-plus-border: #a06000;
            --week-label: #1e2126; --week-label-text: #4a5060;
            --popup-bg: #1a1d22; --popup-border: #363a43; --popup-divider: #2a2d34; --popup-title: #c8cdd6;
            --join-badge-bg: #1a2a4a; --join-badge-text: #7aa5ff;
            --plus-badge-bg: #c47800; --plus-badge-text: #ffffff;
        }
        [data-mode="public"] { --accent: var(--cell-green); --accent-text: var(--cell-green-text); }
        [data-mode="join"]   { --accent: #7aa5ff; --accent-text: #0a1530; }
        [data-mode="plus"]   { --accent: #c47800; --accent-text: #fff; }
        [data-mode="public"] h1 .accent { color: var(--cell-green-text); }
        [data-theme="light"] {
            --bg: #f2f3f5; --panel: #fff; --border: #dde1e8;
            --text: #3a3f4a; --text-strong: #1d1f23; --text-muted: #8a919e;
            --h1: #1d1f23; --toggle-bg: #fff; --toggle-border: #dde1e8; --toggle-text: #3a3f4a;
            --badge-bg: #fff; --badge-border: #dde1e8; --badge-text: #444; --badge-date: #999;
            --shadow: rgba(0,0,0,0.15);
            --cell-empty: #f9f9f9; --cell-empty-text: #ccc;
            --cell-green: #d4edda; --cell-green-text: #155724;
            --cell-red:   #f8d7da; --cell-red-text:   #721c24;
            --cell-mixed: #ede9fe; --cell-mixed-text: #5b21b6;
            --cell-nothumb: #fff3cd; --cell-nothumb-text: #856404;
            --cell-join:  #dce8ff; --cell-join-text:  #1a4acc; --cell-join-border: #a0bcf0;
            --cell-plus:  #c47800; --cell-plus-text:  #ffffff; --cell-plus-border: #a06000;
            --week-label: #f0f1f3; --week-label-text: #9aa0ae;
            --popup-bg: #fff; --popup-border: #dde1e8; --popup-divider: #eee; --popup-title: #3a3f4a;
            --join-badge-bg: #dce8ff; --join-badge-text: #1a4acc;
            --plus-badge-bg: #c47800; --plus-badge-text: #ffffff;
        }
        [data-theme="light"][data-mode="join"] { --accent: #3a6eee; --accent-text: #fff; }
        [data-theme="light"][data-mode="plus"] { --accent: #c47800; --accent-text: #fff; }
        [data-theme="light"][data-mode="public"] h1 .accent { color: var(--cell-green-text); }
        html { transition: background 0.2s, color 0.2s; }
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', system-ui, sans-serif; margin: 0; padding: 20px 16px 60px; background: var(--bg); color: var(--text); min-height: 100vh; }
        h1 { text-align: center; margin: 28px 0 6px; font-size: 28px; font-weight: 700; letter-spacing: -0.5px; color: var(--h1); }
        h1 .accent { color: var(--accent); }
        [data-theme="light"] h1 .accent { background: #1d1f23; color: var(--accent); padding: 2px 12px 3px; border-radius: 6px; display: inline-block; }
        .theme-toggle { position: fixed; top: 68px; right: 18px; background: var(--toggle-bg); border: 1px solid var(--toggle-border); color: var(--toggle-text); font-size: 12px; font-family: inherit; padding: 6px 11px; border-radius: 6px; z-index: 1000; cursor: pointer; line-height: 1.7; transition: border-color 0.2s; }
        .theme-toggle:hover { border-color: var(--accent); }
$pageNavCss
$stickyHeaderCss
$videoPlayerCss
$helpCss
        .version-badge { position: fixed; top: 14px; right: 18px; background: var(--badge-bg); border: 1px solid var(--badge-border); color: var(--badge-text); font-size: 12px; padding: 6px 11px; border-radius: 6px; z-index: 1000; line-height: 1.7; text-align: right; font-variant-numeric: tabular-nums; }
        .version-badge span { display: block; color: var(--badge-date); font-size: 11px; }
        .total-count { text-align: center; font-size: 14px; color: var(--text-muted); margin-bottom: 2px; }
        .gap-count { text-align: center; font-size: 13px; color: var(--text-muted); margin-bottom: 10px; opacity: 0.9; }
        .mode-wrap { display: flex; justify-content: center; align-items: center; gap: 12px; margin: 0 0 14px; flex-wrap: wrap; }
        .mode-toggle { display: inline-flex; background: var(--panel); border: 1px solid var(--border); border-radius: 9px; overflow: hidden; }
        .mode-btn { padding: 8px 18px; border: none; border-right: 1px solid var(--border); background: transparent; color: var(--text-muted); cursor: pointer; font-size: 13px; font-weight: 600; font-family: inherit; transition: background 0.15s, color 0.15s; white-space: nowrap; }
        .mode-btn:last-child { border-right: none; }
        .mode-btn.active { background: var(--accent); color: var(--accent-text); }
        .mode-btn:hover:not(.active) { color: var(--accent); }
        .legend { display: flex; justify-content: center; gap: 20px; margin: 0 0 10px; font-size: 13px; color: var(--text-muted); flex-wrap: wrap; }
        .leg { display: flex; align-items: center; gap: 7px; }
        .leg-dot { width: 13px; height: 13px; border-radius: 3px; flex-shrink: 0; }
        .leg-green { background: var(--cell-green); border: 1px solid #2a6a2a; }
        .leg-join  { background: var(--cell-join);  border: 1px solid var(--cell-join-border); }
        .leg-plus  { background: var(--cell-plus);  border: 1px solid var(--cell-plus-border); }
        .leg-red   { background: var(--cell-red);   border: 1px solid #6a2a2a; }
        .leg-mixed { background: var(--cell-mixed); border: 1px solid #5a3890; }
        .leg-nothumb { background: var(--cell-nothumb); border: 1px solid #8a6010; }
        table { border-collapse: collapse; margin: 0 auto; width: 95%; max-width: 1100px; }
        th, td { padding: 7px 5px; text-align: center; border: 1px solid var(--border); font-size: 13px; position: relative; }
        th { background: var(--panel); color: var(--text-muted); font-weight: 600; font-size: 11px; letter-spacing: 0.04em; text-transform: uppercase; }
        .week-label { background: var(--week-label); color: var(--week-label-text); font-size: 11px; font-weight: 600; white-space: nowrap; min-width: 90px; }
        .week-total { background: var(--week-label); color: var(--week-label-text); font-size: 12px; font-weight: 700; min-width: 32px; }
        .empty { background: var(--cell-empty); color: var(--cell-empty-text); }
        .has-video     { background: var(--cell-green); color: var(--cell-green-text); font-weight: 700; cursor: pointer; transition: filter 0.12s; }
        .missing-video { background: var(--cell-red);   color: var(--cell-red-text);   font-weight: 700; cursor: pointer; transition: filter 0.12s; }
        .mixed-video   { background: var(--cell-mixed); color: var(--cell-mixed-text); font-weight: 700; cursor: pointer; transition: filter 0.12s; }
        .has-join { background: var(--cell-join); color: var(--cell-join-text); font-weight: 700; cursor: pointer; transition: filter 0.12s; }
        .has-plus { background: var(--cell-plus); color: var(--cell-plus-text); font-weight: 700; cursor: pointer; transition: filter 0.12s; }
        .no-thumb-video, .no-thumb-join, .no-thumb-plus { background: var(--cell-nothumb); color: var(--cell-nothumb-text); font-weight: 700; cursor: pointer; transition: filter 0.12s; }
        [data-mode="join"] .has-video { background: var(--cell-join); color: var(--cell-join-text); }
        [data-mode="plus"] .has-video { background: var(--cell-plus); color: var(--cell-plus-text); }
        [data-mode="join"] .no-thumb-video { background: var(--cell-nothumb); color: var(--cell-nothumb-text); }
        [data-mode="plus"] .no-thumb-video { background: var(--cell-nothumb); color: var(--cell-nothumb-text); }
        .has-video:hover, .missing-video:hover, .mixed-video:hover, .has-join:hover, .has-plus:hover, .no-thumb-video:hover, .no-thumb-join:hover, .no-thumb-plus:hover { filter: brightness(1.25); }
        .cbadge { position: absolute; top: 2px; right: 3px; font-size: 9px; background: rgba(0,0,0,0.3); padding: 0 3px; border-radius: 6px; color: inherit; font-weight: 400; line-height: 1.6; }
        .month-header { background: var(--panel); color: var(--text-strong); font-size: 14px; padding: 9px 14px !important; font-weight: 700; text-align: left !important; border-left: 3px solid var(--accent); letter-spacing: 0.01em; }
        #popup { position: fixed; display: none; z-index: 2000; background: var(--popup-bg); border: 1px solid var(--popup-border); border-radius: 10px; padding: 10px; width: min(260px, calc(100vw - 20px)); max-height: 75vh; overflow-y: auto; box-shadow: 0 8px 32px var(--shadow); }
        .popup-date { font-size: 10px; color: var(--text-muted); font-weight: 700; letter-spacing: 0.08em; text-transform: uppercase; margin-bottom: 8px; }
        .popup-card { margin-bottom: 10px; padding-bottom: 10px; border-bottom: 1px solid var(--popup-divider); }
        .popup-card:last-child { border-bottom: none; margin-bottom: 0; padding-bottom: 0; }
        .popup-card a { display: block; }
        .popup-card img { width: 100%; border-radius: 5px; display: block; max-height: 112px; object-fit: cover; }
        .popup-card a:hover img, .popup-card .popup-thumb:hover img { opacity: 0.82; }
        .popup-card .popup-thumb { display: block; cursor: pointer; }
        .popup-title { font-size: 12px; color: var(--popup-title); margin-top: 6px; line-height: 1.4; }
        .popup-missing-badge { display: inline-block; background: #7a2020; color: #ffaaaa; font-size: 9px; font-weight: 700; padding: 1px 5px; border-radius: 3px; margin-top: 4px; letter-spacing: 0.06em; text-transform: uppercase; }
        .popup-type-badge { display: inline-block; font-size: 9px; font-weight: 700; padding: 1px 5px; border-radius: 3px; margin-top: 4px; margin-left: 4px; letter-spacing: 0.06em; text-transform: uppercase; }
        .popup-type-badge.join { background: var(--join-badge-bg); color: var(--join-badge-text); }
        .popup-type-badge.plus { background: var(--plus-badge-bg); color: var(--plus-badge-text); }
        .popup-nothumb-badge { display: inline-block; background: #4a3410; color: #f0c060; font-size: 9px; font-weight: 700; padding: 1px 5px; border-radius: 3px; margin-top: 4px; letter-spacing: 0.06em; text-transform: uppercase; }
        [data-theme="light"] .popup-nothumb-badge { background: #fff3cd; color: #856404; }
    </style>
</head>
<body>
    <div class="version-badge">$version<span>$currentDate</span></div>
    <button class="theme-toggle" id="theme-toggle" onclick="toggleTheme()">&#9728; Light</button>
$helpBtnHtml
$(Get-PageNavHtml 'calendar')
    <header class="page-header">
    <h1>Storror <span class="accent">Upload Calendar</span></h1>
    <p class="total-count" id="count-display">$calInitMainCount</p>
    <p class="gap-count" id="gap-count-display"$calInitGapStyle>$calInitGapCount</p>
    <div class="mode-wrap">
        <div class="mode-toggle">
            <button class="mode-btn" data-mode="all"    onclick="switchMode('all')">All</button>
            <button class="mode-btn" data-mode="public" onclick="switchMode('public')">Public</button>
            <button class="mode-btn" data-mode="join"   onclick="switchMode('join')">Join</button>
            <button class="mode-btn" data-mode="plus"   onclick="switchMode('plus')">Storror+</button>
        </div>
        <div class="mode-toggle" id="click-mode-toggle">
            <button class="mode-btn click-mode-btn" data-click="link" onclick="switchClickMode('link')">Link mode</button>
            <button class="mode-btn click-mode-btn" data-click="view" onclick="switchClickMode('view')">View mode</button>
        </div>
    </div>
    <div class="legend" id="legend"></div>
    <div id="year-nav" class="year-nav"></div>
    </header>
<table>
<thead><tr>
<th>Week of</th><th>Mon</th><th>Tue</th><th>Wed</th><th>Thu</th><th>Fri</th><th>Sat</th><th>Sun</th><th>Total</th>
</tr></thead>
<tbody>
"@

$calJsPart1 = @"
</tbody></table>
$videoModalHtml
$helpModalHtml
<div id="popup"></div>
<script>
var COUNTS = {pub:$cntPub,join:$cntJoin,plus:$cntPlus,pubMiss:$cntMissPub,joinMiss:$cntMissJoin,plusMiss:$cntMissPlus,pubNT:$noThumbPub,joinNT:$noThumbJoin,plusNT:$noThumbPlus,pubND:$noDatePub,joinND:$noDateJoin,plusND:$noDatePlus};
var currentMode = localStorage.getItem('contentMode') || 'all';
var clickMode = localStorage.getItem('calendarClickMode') || 'link';
var videos =
"@

$calJsPart2 = @'
;
(function(){
    var byDate = {};
    for (var i = 0; i < videos.length; i++) {
        var v = videos[i];
        if (!byDate[v.date]) byDate[v.date] = [];
        byDate[v.date].push(v);
    }

    function esc(s) {
        if (!s) return '';
        return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
    }

    // ---- Theme ----
    window.toggleTheme = function() {
        var el = document.documentElement, btn = document.getElementById('theme-toggle');
        var isLight = el.getAttribute('data-theme') === 'light';
        if (isLight) { el.removeAttribute('data-theme'); btn.textContent = '\u2600 Light'; localStorage.setItem('theme','dark'); }
        else { el.setAttribute('data-theme','light'); btn.textContent = '\u263e Dark'; localStorage.setItem('theme','light'); }
    };

    // ---- Mode switching ----
    window.switchMode = function(newMode) {
        if (newMode === currentMode) return;
        applyMode(newMode);
    };

    function applyMode(mode) {
        currentMode = mode;
        document.documentElement.setAttribute('data-mode', mode);
        localStorage.setItem('contentMode', mode);
        var btns = document.getElementsByClassName('mode-btn');
        for (var i = 0; i < btns.length; i++) {
            btns[i].classList.toggle('active', btns[i].getAttribute('data-mode') === mode);
        }
        updateCountDisplay();
        updateLegend();
        updateCalendarCells(mode);
    }

    function updateCountDisplay() {
        var mainEl = document.getElementById('count-display');
        var gapEl = document.getElementById('gap-count-display');
        if (!mainEl) return;
        var m = currentMode;
        var mainParts = [];
        var gapParts = [];
        if (m === 'all') {
            if (COUNTS.pub  + COUNTS.pubMiss  > 0) mainParts.push(COUNTS.pub  + ' public');
            if (COUNTS.join + COUNTS.joinMiss > 0) mainParts.push(COUNTS.join + ' join');
            if (COUNTS.plus + COUNTS.plusMiss > 0) mainParts.push(COUNTS.plus + ' storror+');
            var miss = COUNTS.pubMiss + COUNTS.joinMiss + COUNTS.plusMiss;
            var nthumb = COUNTS.pubNT + COUNTS.joinNT + COUNTS.plusNT;
            var ndate = COUNTS.pubND + COUNTS.joinND + COUNTS.plusND;
            if (nthumb > 0) gapParts.push(nthumb + ' need thumbnails');
            if (ndate > 0)  gapParts.push(ndate + ' need date');
            if (miss > 0)  gapParts.push(miss + ' not archived');
        } else if (m === 'public') {
            mainParts.push(COUNTS.pub + ' archived');
            if (COUNTS.pubNT) gapParts.push(COUNTS.pubNT + ' need thumbnails');
            if (COUNTS.pubND) gapParts.push(COUNTS.pubND + ' need date');
            if (COUNTS.pubMiss) gapParts.push(COUNTS.pubMiss + ' not archived');
        } else if (m === 'join') {
            mainParts.push(COUNTS.join + ' join archived');
            if (COUNTS.joinNT) gapParts.push(COUNTS.joinNT + ' need thumbnails');
            if (COUNTS.joinND) gapParts.push(COUNTS.joinND + ' need date');
            if (COUNTS.joinMiss) gapParts.push(COUNTS.joinMiss + ' not archived');
        } else if (m === 'plus') {
            mainParts.push(COUNTS.plus + ' storror+ archived');
            if (COUNTS.plusNT) gapParts.push(COUNTS.plusNT + ' need thumbnails');
            if (COUNTS.plusND) gapParts.push(COUNTS.plusND + ' need date');
            if (COUNTS.plusMiss) gapParts.push(COUNTS.plusMiss + ' not archived');
        }
        mainEl.innerHTML = mainParts.join(' &bull; ');
        if (gapEl) {
            if (gapParts.length > 0) {
                gapEl.innerHTML = gapParts.join(' &bull; ');
                gapEl.style.display = '';
            } else {
                gapEl.innerHTML = '';
                gapEl.style.display = 'none';
            }
        }
    }

    function updateLegend() {
        var el = document.getElementById('legend');
        if (!el) return;
        var m = currentMode;
        if (m === 'all') {
            el.innerHTML =
                '<span class="leg"><span class="leg-dot leg-green"></span>Public</span>' +
                '<span class="leg"><span class="leg-dot leg-join"></span>Join</span>' +
                '<span class="leg"><span class="leg-dot leg-plus"></span>Storror+</span>' +
                '<span class="leg"><span class="leg-dot leg-nothumb"></span>Needs thumbnail</span>' +
                '<span class="leg"><span class="leg-dot leg-red"></span>Not archived</span>' +
                '<span class="leg"><span class="leg-dot leg-mixed"></span>Mixed</span>';
        } else {
            var lbl = m === 'join' ? 'Join archived' : m === 'plus' ? 'Storror+ archived' : 'Archived';
            var dotCls = m === 'join' ? 'leg-join' : m === 'plus' ? 'leg-plus' : 'leg-green';
            el.innerHTML =
                '<span class="leg"><span class="leg-dot ' + dotCls + '"></span>' + lbl + '</span>' +
                '<span class="leg"><span class="leg-dot leg-nothumb"></span>Needs thumbnail</span>' +
                '<span class="leg"><span class="leg-dot leg-red"></span>Not archived</span>' +
                '<span class="leg"><span class="leg-dot leg-mixed"></span>Mixed</span>';
        }
    }

    function computeCellClass(pub, pubnt, join, joinnt, plus, plusnt, pmiss, jmiss, smiss, mode) {
        if (mode === 'all') {
            var total = pub + pubnt + join + joinnt + plus + plusnt + pmiss + jmiss + smiss;
            if (total === 0) return 'empty';
            var kinds = 0;
            if (plus > 0 || plusnt > 0) kinds++;
            if (join > 0 || joinnt > 0) kinds++;
            if (pub > 0 || pubnt > 0) kinds++;
            if (pmiss + jmiss + smiss > 0) kinds++;
            if (kinds > 1) return 'mixed-video';
            if (plus > 0) return 'has-plus';
            if (join > 0) return 'has-join';
            if (pub > 0) return 'has-video';
            if (plusnt > 0) return 'no-thumb-plus';
            if (joinnt > 0) return 'no-thumb-join';
            if (pubnt > 0) return 'no-thumb-video';
            return 'missing-video';
        }
        var a, nt, miss;
        if (mode === 'public') { a = pub; nt = pubnt; miss = pmiss; }
        else if (mode === 'join') { a = join; nt = joinnt; miss = jmiss; }
        else { a = plus; nt = plusnt; miss = smiss; }
        var t = a + nt + miss;
        if (t === 0) return 'empty';
        var kinds = (a > 0 ? 1 : 0) + (nt > 0 ? 1 : 0) + (miss > 0 ? 1 : 0);
        if (kinds > 1) return 'mixed-video';
        if (a > 0) return 'has-video';
        if (nt > 0) return 'no-thumb-video';
        return 'missing-video';
    }

    function updateCalendarCells(mode) {
        var cells = document.querySelectorAll('td[data-date]');
        for (var i = 0; i < cells.length; i++) {
            var cell = cells[i];
            var pub    = +cell.getAttribute('data-pub')    || 0;
            var pubnt  = +cell.getAttribute('data-pubnt')  || 0;
            var join   = +cell.getAttribute('data-join')   || 0;
            var joinnt = +cell.getAttribute('data-joinnt') || 0;
            var plus   = +cell.getAttribute('data-plus')   || 0;
            var plusnt = +cell.getAttribute('data-plusnt') || 0;
            var pmiss  = +cell.getAttribute('data-pmiss')  || 0;
            var jmiss  = +cell.getAttribute('data-jmiss')  || 0;
            var smiss  = +cell.getAttribute('data-smiss')  || 0;
            var newCls = computeCellClass(pub, pubnt, join, joinnt, plus, plusnt, pmiss, jmiss, smiss, mode);
            cell.className = newCls;

            var total = mode === 'all'    ? pub + pubnt + join + joinnt + plus + plusnt + pmiss + jmiss + smiss
                      : mode === 'public' ? pub + pubnt + pmiss
                      : mode === 'join'   ? join + joinnt + jmiss
                                          : plus + plusnt + smiss;
            var badge = cell.querySelector('.cbadge');
            if (total > 1) {
                if (!badge) { badge = document.createElement('span'); badge.className = 'cbadge'; cell.appendChild(badge); }
                badge.textContent = total;
            } else if (badge) { badge.parentNode.removeChild(badge); }
        }
    }

    // ---- Year navigation ----
    var headers = document.querySelectorAll('.month-header');
    var years = [], seenY = {};
    for (var hi = 0; hi < headers.length; hi++) {
        var y = headers[hi].id.slice(3, 7);
        if (!seenY[y]) { seenY[y] = true; years.push(y); }
    }
    var nav = document.getElementById('year-nav');
    for (var yi = 0; yi < years.length; yi++) {
        (function(yr) {
            var b = document.createElement('button');
            b.textContent = yr; b.className = 'year-btn';
            b.onclick = function() {
                var el = document.querySelector('[id^="ym-' + yr + '"]');
                if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
            };
            nav.appendChild(b);
        })(years[yi]);
    }

    // ---- Link / View click mode ----
    window.switchClickMode = function(mode) {
        if (mode !== 'link' && mode !== 'view') mode = 'link';
        clickMode = mode;
        localStorage.setItem('calendarClickMode', mode);
        var btns = document.getElementsByClassName('click-mode-btn');
        for (var i = 0; i < btns.length; i++) {
            btns[i].classList.toggle('active', btns[i].getAttribute('data-click') === mode);
        }
    };

    function applyClickModeButtons() {
        window.switchClickMode(clickMode);
    }

    // ---- Hover popup ----
    var popup = document.getElementById('popup');
    var hideTimer = null;

    window.SP = function(e, cell) {
        clearTimeout(hideTimer);
        var ds   = cell.getAttribute('data-date');
        var vids = byDate[ds] || [];
        if (currentMode !== 'all') {
            vids = vids.filter(function(v) { return v.type === currentMode; });
        }
        if (vids.length === 0) return;
        var h = '<div class="popup-date">' + ds + '</div>';
        for (var i = 0; i < vids.length; i++) {
            var v    = vids[i];
            var link = v.yt || v.sp || v.wb;
            var img  = '<img src="' + esc(v.thumb) + '" alt="">';
            var lnk;
            if (clickMode === 'view' && v.local) {
                lnk = '<div class="popup-thumb" data-local="' + esc(v.local) + '" data-title="' + esc(v.title || '') + '" onclick="document.getElementById(\'popup\').style.display=\'none\'; openLocalVideo(this)">' + img + '</div>';
            } else {
                lnk = link ? '<a href="' + esc(link) + '" target="_blank" rel="noopener">' + img + '</a>' : img;
            }
            var bdg  = !v.archived ? '<span class="popup-missing-badge">Not archived</span>'
                     : !v.hasThumb ? '<span class="popup-nothumb-badge">Needs thumbnail</span>' : '';
            var tbdg = '';
            if (currentMode === 'all') {
                if (v.type === 'join') tbdg = '<span class="popup-type-badge join">JOIN</span>';
                else if (v.type === 'plus') tbdg = '<span class="popup-type-badge plus">STORROR+</span>';
            }
            h += '<div class="popup-card">' + lnk + '<div class="popup-title">' + esc(v.title) + '</div>' + bdg + tbdg + '</div>';
        }
        popup.innerHTML = h;
        popup.style.display = 'block';
        requestAnimationFrame(function() {
            var r  = cell.getBoundingClientRect();
            var pw = popup.offsetWidth, ph = popup.offsetHeight;
            var left = r.right + 12;
            if (left + pw > window.innerWidth - 10) left = r.left - pw - 12;
            var top = r.top;
            if (top + ph > window.innerHeight - 10) top = window.innerHeight - ph - 10;
            popup.style.left = Math.max(10, left) + 'px';
            popup.style.top  = Math.max(10, top)  + 'px';
        });
    };

    window.SH = function() {
        hideTimer = setTimeout(function() { popup.style.display = 'none'; }, 200);
    };

    popup.addEventListener('mouseenter', function() { clearTimeout(hideTimer); });
    popup.addEventListener('mouseleave', function() { popup.style.display = 'none'; });

    // ---- Initialise ----
    (function() {
        var btn = document.getElementById('theme-toggle');
        if (localStorage.getItem('theme') === 'light') btn.textContent = '\u263e Dark';
        applyClickModeButtons();
        applyMode(currentMode);
    })();
})();
</script>
</body>
</html>
'@

$calendarHtml = $calPart1 + $calBodyStr + $calJsPart1 + $calJson + ";`n" + $videoPlayerJs + "`n" + $helpModalJs + $calJsPart2
$calendarHtml | Out-File -Encoding UTF8 $calendarOutput
Write-Host "Calendar.html created!" -ForegroundColor Green

# =============================================================
# LIST.HTML  (archived videos — single-column list)
# =============================================================

$listVideos = @($archivedPub) + @($archivedJoin) + @($archivedPlus) |
    Where-Object { Test-InArchive $_ } |
    Sort-Object { if ($_.Date) { $_.Date } else { '9999-12-31' } }, Title

$listInitMainParts = @()
if ($cntPub  -gt 0) { $listInitMainParts += "$cntPub public" }
if ($cntJoin -gt 0) { $listInitMainParts += "$cntJoin join" }
if ($cntPlus -gt 0) { $listInitMainParts += "$cntPlus storror+" }
$listInitMainCount = if ($listInitMainParts.Count -gt 0) { $listInitMainParts -join ' &bull; ' } else { '0 videos' }

$listRows = foreach ($v in $listVideos) {
    $displayTitle = Get-VideoDisplayTitle $v
    $et       = EscHtml $displayTitle
    $dateDisp = if ($v.Date) { $v.Date } else { 'Unknown' }
    $link     = if ($v.YoutubeUrl) { $v.YoutubeUrl } elseif ($v.StorrorPlusUrl) { $v.StorrorPlusUrl } else { $null }
    $titleHtml = if ($link) { "<a class='e-link' href='$link' target='_blank' rel='noopener'>$et</a>" } else { $et }
    $typeBadge = switch ($v.ContentType) {
        'join'  { "<span class='type-badge join-badge'>JOIN</span>" }
        'plus'  { "<span class='type-badge plus-badge'>STORROR+</span>" }
        default { "" }
    }
    $ytId = if ($v.YoutubeUrl -match 'v=([A-Za-z0-9_-]{11})') { $Matches[1] } else { $null }
    $copyRaw = if ($v.Date -and $displayTitle) { "$($v.Date) - $displayTitle" }
               elseif ($v.Date) { $v.Date }
               else { $displayTitle }
    if ($ytId) { $copyRaw += " [$ytId]" }
    $copyAttr = EscHtml $copyRaw
    "<div class='list-entry' data-type='$($v.ContentType)' data-copy='$copyAttr'><span class='e-date'>$dateDisp</span><span class='e-title'>$titleHtml$typeBadge</span></div>"
}
$listRowsStr = $listRows -join "`n"

$listHtml = @"
<!DOCTYPE html>
<html>
<head>
    <title>Storror Video List</title>
    <script>
    (function(){
        var t=localStorage.getItem('theme'), m=localStorage.getItem('contentMode')||'all';
        if(t==='light') document.documentElement.setAttribute('data-theme','light');
        document.documentElement.setAttribute('data-mode',m);
    })();
    </script>
    <style>
        *, *::before, *::after { box-sizing: border-box; }
        :root {
            --bg: #1d1f23; --panel: #272a30; --border: #363a43;
            --text: #c8cdd6; --text-strong: #dde1e8; --text-muted: #5a6070;
            --h1: #f0f0f0; --accent: #eafb53; --accent-text: #111;
            --toggle-bg: #272a30; --toggle-border: #363a43; --toggle-text: #c8cdd6;
            --badge-bg: #272a30; --badge-border: #363a43; --badge-text: #ccc; --badge-date: #555;
            --row-hover: #21242a;
            --cell-green: #1a3a1a; --cell-green-text: #a8e6a8;
            --join-badge-bg: #1a2a4a; --join-badge-text: #7aa5ff;
            --plus-badge-bg: #c47800; --plus-badge-text: #ffffff;
        }
        [data-mode="public"] { --accent: var(--cell-green); --accent-text: var(--cell-green-text); }
        [data-mode="join"]   { --accent: #7aa5ff; --accent-text: #0a1530; }
        [data-mode="plus"]   { --accent: #c47800; --accent-text: #fff; }
        [data-mode="public"] h1 .accent { color: var(--cell-green-text); }
        [data-theme="light"] {
            --bg: #f2f3f5; --panel: #fff; --border: #dde1e8;
            --text: #3a3f4a; --text-strong: #1d1f23; --text-muted: #8a919e;
            --h1: #1d1f23; --toggle-bg: #fff; --toggle-border: #dde1e8; --toggle-text: #3a3f4a;
            --badge-bg: #fff; --badge-border: #dde1e8; --badge-text: #444; --badge-date: #999;
            --row-hover: #eef0f4;
            --cell-green: #d4edda; --cell-green-text: #155724;
            --join-badge-bg: #dce8ff; --join-badge-text: #1a4acc;
            --plus-badge-bg: #c47800; --plus-badge-text: #ffffff;
        }
        [data-theme="light"][data-mode="join"] { --accent: #3a6eee; --accent-text: #fff; }
        [data-theme="light"][data-mode="plus"] { --accent: #c47800; --accent-text: #fff; }
        [data-theme="light"][data-mode="public"] h1 .accent { color: var(--cell-green-text); }
        html { transition: background 0.2s, color 0.2s; }
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', system-ui, sans-serif; margin: 0; padding: 20px 16px 60px; background: var(--bg); color: var(--text); min-height: 100vh; }
        h1 { text-align: center; margin: 28px 0 6px; font-size: 28px; font-weight: 700; letter-spacing: -0.5px; color: var(--h1); }
        h1 .accent { color: var(--accent); }
        [data-theme="light"] h1 .accent { background: #1d1f23; color: var(--accent); padding: 2px 12px 3px; border-radius: 6px; display: inline-block; }
        .theme-toggle { position: fixed; top: 68px; right: 18px; background: var(--toggle-bg); border: 1px solid var(--toggle-border); color: var(--toggle-text); font-size: 12px; font-family: inherit; padding: 6px 11px; border-radius: 6px; z-index: 1000; cursor: pointer; line-height: 1.7; transition: border-color 0.2s; }
        .theme-toggle:hover { border-color: var(--accent); }
$pageNavCss
$stickyHeaderCss
$helpCss
        .version-badge { position: fixed; top: 14px; right: 18px; background: var(--badge-bg); border: 1px solid var(--badge-border); color: var(--badge-text); font-size: 12px; padding: 6px 11px; border-radius: 6px; z-index: 1000; line-height: 1.7; text-align: right; font-variant-numeric: tabular-nums; }
        .version-badge span { display: block; color: var(--badge-date); font-size: 11px; }
        .total-count { text-align: center; font-size: 14px; color: var(--text-muted); margin-bottom: 14px; }
        .mode-wrap { display: flex; justify-content: center; margin: 0 0 10px; }
        .mode-toggle { display: inline-flex; background: var(--panel); border: 1px solid var(--border); border-radius: 9px; overflow: hidden; }
        .mode-btn { padding: 8px 18px; border: none; border-right: 1px solid var(--border); background: transparent; color: var(--text-muted); cursor: pointer; font-size: 13px; font-weight: 600; font-family: inherit; transition: background 0.15s, color 0.15s; white-space: nowrap; }
        .mode-btn:last-child { border-right: none; }
        .mode-btn.active { background: var(--accent); color: var(--accent-text); }
        .mode-btn:hover:not(.active) { color: var(--accent); }
        .copy-wrap { display: flex; justify-content: center; margin: 0 0 20px; }
        .copy-btn { padding: 8px 16px; border: 1px solid var(--border); background: var(--panel); color: var(--text-muted); border-radius: 9px; cursor: pointer; font-size: 13px; font-weight: 600; font-family: inherit; transition: border-color 0.15s, color 0.15s, background 0.15s; white-space: nowrap; }
        .copy-btn:hover { border-color: var(--accent); color: var(--accent); }
        .copy-btn.copied { border-color: var(--accent); color: var(--accent); }
        .list-wrap { max-width: 920px; margin: 0 auto; border: 1px solid var(--border); border-radius: 10px; overflow: hidden; }
        .list-header { display: flex; align-items: center; padding: 8px 16px; background: var(--panel); border-bottom: 2px solid var(--border); font-size: 11px; font-weight: 700; letter-spacing: 0.06em; text-transform: uppercase; color: var(--text-muted); }
        .list-header .h-date  { width: 110px; flex-shrink: 0; }
        .list-header .h-title { flex: 1; }
        .list-entry { display: flex; align-items: baseline; padding: 10px 16px; border-bottom: 1px solid var(--border); transition: background 0.12s; }
        .list-entry:last-child { border-bottom: none; }
        .list-entry:hover { background: var(--row-hover); }
        .list-entry.hidden { display: none; }
        .e-date  { width: 110px; flex-shrink: 0; font-family: 'SF Mono','Consolas',monospace; font-size: 12px; color: var(--text-muted); }
        .e-title { flex: 1; font-size: 13px; color: var(--text-strong); line-height: 1.45; }
        .e-link  { color: var(--text-strong); text-decoration: none; }
        .e-link:hover { color: var(--accent); text-decoration: underline; }
        .type-badge { display: none; font-size: 10px; font-weight: 700; padding: 1px 6px; border-radius: 4px; margin-left: 7px; letter-spacing: 0.06em; text-transform: uppercase; vertical-align: middle; }
        [data-mode="all"] .type-badge { display: inline-block; }
        .join-badge { background: var(--join-badge-bg); color: var(--join-badge-text); }
        .plus-badge { background: var(--plus-badge-bg); color: var(--plus-badge-text); }
    </style>
</head>
<body>
    <div class="version-badge">$version<span>$currentDate</span></div>
    <button class="theme-toggle" id="theme-toggle" onclick="toggleTheme()">&#9728; Light</button>
$helpBtnHtml
$(Get-PageNavHtml 'list')
    <header class="page-header">
    <h1>Storror <span class="accent">Video List</span></h1>
    <p class="total-count" id="count-display">$listInitMainCount</p>
    <div class="mode-wrap">
        <div class="mode-toggle">
            <button class="mode-btn" data-mode="all"    onclick="switchMode('all')">All</button>
            <button class="mode-btn" data-mode="public" onclick="switchMode('public')">Public</button>
            <button class="mode-btn" data-mode="join"   onclick="switchMode('join')">Join</button>
            <button class="mode-btn" data-mode="plus"   onclick="switchMode('plus')">Storror+</button>
        </div>
    </div>
    <div class="copy-wrap">
        <button class="copy-btn" id="copy-list-btn" onclick="copyListToClipboard()">Copy list to clipboard</button>
    </div>
    </header>
    <div class="list-wrap">
        <div class="list-header"><span class="h-date">Date</span><span class="h-title">Title</span></div>
$listRowsStr
    </div>
$helpModalHtml
<script>
var COUNTS = {pub:$cntPub,join:$cntJoin,plus:$cntPlus};
var currentMode = localStorage.getItem('contentMode') || 'all';
"@

$listHtml += @'

function toggleTheme() {
    var el = document.documentElement, btn = document.getElementById('theme-toggle');
    var isLight = el.getAttribute('data-theme') === 'light';
    if (isLight) { el.removeAttribute('data-theme'); btn.textContent = '\u2600 Light'; localStorage.setItem('theme','dark'); }
    else { el.setAttribute('data-theme','light'); btn.textContent = '\u263e Dark'; localStorage.setItem('theme','light'); }
}

function switchMode(newMode) {
    if (newMode === currentMode) return;
    applyMode(newMode);
}

function applyMode(mode) {
    currentMode = mode;
    document.documentElement.setAttribute('data-mode', mode);
    localStorage.setItem('contentMode', mode);
    var btns = document.getElementsByClassName('mode-btn');
    for (var i = 0; i < btns.length; i++) {
        btns[i].classList.toggle('active', btns[i].getAttribute('data-mode') === mode);
    }
    updateCountDisplay();
    filterList();
}

function updateCountDisplay() {
    var el = document.getElementById('count-display');
    if (!el) return;
    var m = currentMode;
    if (m === 'all') {
        var parts = [];
        if (COUNTS.pub  > 0) parts.push(COUNTS.pub  + ' public');
        if (COUNTS.join > 0) parts.push(COUNTS.join + ' join');
        if (COUNTS.plus > 0) parts.push(COUNTS.plus + ' storror+');
        el.innerHTML = parts.join(' &bull; ');
    } else if (m === 'public') {
        el.textContent = COUNTS.pub + ' public videos';
    } else if (m === 'join') {
        el.textContent = COUNTS.join + ' join videos';
    } else if (m === 'plus') {
        el.textContent = COUNTS.plus + ' storror+ videos';
    }
}

function filterList() {
    var entries = document.getElementsByClassName('list-entry');
    for (var i = 0; i < entries.length; i++) {
        var t = entries[i].getAttribute('data-type');
        entries[i].classList.toggle('hidden', currentMode !== 'all' && currentMode !== t);
    }
}

function copyListToClipboard() {
    var entries = document.getElementsByClassName('list-entry');
    var lines = [];
    for (var i = 0; i < entries.length; i++) {
        if (entries[i].classList.contains('hidden')) continue;
        var line = entries[i].getAttribute('data-copy');
        if (line) lines.push(line);
    }
    var text = lines.join('\n');
    var btn = document.getElementById('copy-list-btn');
    function done() {
        if (!btn) return;
        btn.textContent = 'Copied!';
        btn.classList.add('copied');
        setTimeout(function() {
            btn.textContent = 'Copy list to clipboard';
            btn.classList.remove('copied');
        }, 2000);
    }
    function fallback() {
        var ta = document.createElement('textarea');
        ta.value = text;
        ta.style.position = 'fixed';
        ta.style.left = '-9999px';
        document.body.appendChild(ta);
        ta.select();
        try { document.execCommand('copy'); done(); } catch (e) {}
        document.body.removeChild(ta);
    }
    if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done).catch(fallback);
    } else {
        fallback();
    }
}

(function() {
    var btn = document.getElementById('theme-toggle');
    if (localStorage.getItem('theme') === 'light') btn.textContent = '\u263e Dark';
    applyMode(currentMode);
})();
'@

$listHtml += $helpModalJs

$listHtml += @'
</script>
</body>
</html>
'@

$listHtml | Out-File -Encoding UTF8 $listOutput
Write-Host "List.html created!" -ForegroundColor Green

# =============================================================
# MISSING-VIDEOS.HTML  (archive gaps: not in archive + needs thumbnail)
# =============================================================

function Get-PreviewFileList {
    if (-not (Test-Path $thumbFolderPreview)) { return @() }
    @(Get-ChildItem -Path $thumbFolderPreview -File |
        Where-Object { $_.Extension -match '\.(jpg|jpeg|webp|png)$' } |
        Sort-Object Name)
}

function Resolve-PreviewPaths($v, $previewFiles) {
    if ($previewFiles.Count -eq 0) { return @() }
    $ytId = if ($v.YoutubeUrl -match 'v=([A-Za-z0-9_-]{11})') { $Matches[1] } else { '' }
    $matched = [System.Collections.Generic.List[string]]::new()
    $seen = @{}

    foreach ($f in $previewFiles) {
        $fn  = $f.Name
        $hit = $false
        if ($ytId -and $fn -match "\[$([regex]::Escape($ytId))\]") {
            $hit = $true
        }
        elseif ($v.Date -and $fn.Contains($v.Date)) {
            $titleNorm = ($v.Title -replace '[^a-zA-Z0-9]', '').ToLower()
            if ($titleNorm.Length -ge 6) {
                $fnNorm = ($fn -replace '[^a-zA-Z0-9]', '').ToLower()
                $chunk  = $titleNorm.Substring(0, [Math]::Min(14, $titleNorm.Length))
                if ($fnNorm.Contains($chunk)) { $hit = $true }
            }
        }
        elseif ($v.ThumbPath -match '/([^/]+)\.(jpg|jpeg|webp|png)$') {
            $thumbBase = [System.IO.Path]::GetFileNameWithoutExtension($Matches[1])
            $stem = ($thumbBase -replace '(?i)\s*\[no-thumbnail\].*$', '').Trim()
            if ($stem.Length -ge 8 -and $fn.Contains($stem.Substring(0, [Math]::Min(40, $stem.Length)))) {
                $hit = $true
            }
        }
        if ($hit -and -not $seen[$fn]) {
            $seen[$fn] = $true
            $matched.Add("../Thumbnails-Preview/$fn")
        }
    }
    @($matched)
}

$previewFiles = Get-PreviewFileList

function Build-GapEntryRow($v, $section, $previewFiles) {
    $displayTitle = Get-VideoDisplayTitle $v
    $eTitle = EscHtml $displayTitle
    $eThumb = EscUrlAttr $v.ThumbPath
    $eYt    = EscHtml $v.YoutubeUrl
    $eWb    = EscHtml $v.WaybackUrl
    $eSp    = EscHtml $v.StorrorPlusUrl
    $ytId   = if ($v.YoutubeUrl -match 'v=([A-Za-z0-9_-]{11})') { $Matches[1] } else { '' }
    $spAttr = if ($v.StorrorPlusUrl) { " data-sp='$eSp'" } else { "" }
    $badgeAttr = if ($section -eq 'needs-thumb') { " data-badge='Needs thumbnail'" } else { " data-badge='Not archived'" }

    if ($v.ContentType -eq 'plus') {
        $ytCell = if ($v.StorrorPlusUrl) { "<a class='yt-id' href='$eSp' target='_blank' rel='noopener'>storror+</a>" } else { "<span class='yt-id no-link'>storror+</span>" }
        $wbCell = ""
    } else {
        $ytCell = if ($v.YoutubeUrl) { "<a class='yt-id' href='$eYt' target='_blank' rel='noopener'>$ytId</a>" } else { "<span class='yt-id no-link'>$ytId</span>" }
        $wbCell = if ($v.WaybackUrl) { " <a class='wb-btn' href='$eWb' target='_blank' rel='noopener' title='Wayback Machine'>&#127760;</a>" } else { "" }
    }

    $typeBadge = switch ($v.ContentType) {
        'join'  { "<span class='type-badge join-badge'>JOIN</span>" }
        'plus'  { "<span class='type-badge plus-badge'>STORROR+</span>" }
        default { "<span class='type-badge public-badge'>PUBLIC</span>" }
    }
    $typeCell = "<span class='e-type'>$typeBadge</span>"
    $showNeedsDate = Test-NeedsDate $v.Date
    $needsDateAttr = if ($showNeedsDate) { " data-needs-date='1'" } else { "" }
    $dateBadge     = if ($showNeedsDate) { "<span class='row-badge needs-date-badge'>Needs date</span>" } else { "" }
    $needsThumbAttr = if ($section -eq 'not-archived' -and -not $v.HasThumbnail) { " data-needs-thumb='1'" } else { "" }
    $notArchivedAttr  = if (Test-NotInArchive $v) { " data-not-archived='1'" } else { "" }
    $notArchivedBadge = if (Test-NotInArchive $v) { "<span class='row-badge not-archived-badge'>Not archived</span>" } else { "" }

    $dateCell = if ($v.Date) {
        "<span class='e-date'>$($v.Date)</span>"
    } else {
        "<span class='e-date'><span class='status-pill status-missing'>Missing</span></span>"
    }

    if ($section -eq 'not-archived') {
        $statusCell = if ($v.HasThumbnail) {
            "<span class='e-status'><span class='status-pill status-yes'>Yes</span></span>"
        } else {
            "<span class='e-status'><span class='status-pill status-no'>No</span></span>"
        }
        $previewAttr = ""
    } else {
        $previewPaths = Resolve-PreviewPaths $v $previewFiles
        $hasPreview   = $previewPaths.Count -gt 0
        $statusCell   = if ($hasPreview) {
            "<span class='e-status'><span class='status-pill status-yes'>Yes</span></span>"
        } else {
            "<span class='e-status'><span class='status-pill status-no'>No</span></span>"
        }
        $previewAttr = if ($hasPreview) { " data-preview='" + (EscHtml (($previewPaths | ForEach-Object { EscUrlPath $_ }) -join '|')) + "'" } else { "" }
    }

    "<div class='entry' data-section='$section' data-type='$($v.ContentType)' data-thumb='$eThumb' data-title='$eTitle' data-yt='$eYt'$spAttr$badgeAttr$needsDateAttr$needsThumbAttr$notArchivedAttr$previewAttr onmouseenter='SP(event,this)' onmouseleave='SH()'>$dateCell<span class='e-title'>$eTitle$notArchivedBadge$dateBadge</span><span class='e-meta'>$ytCell$wbCell</span>$statusCell$typeCell</div>"
}

$noVideoFromScan = @($archivedPub + $archivedJoin + $archivedPlus | Where-Object { -not $_.IsArchived -and $_.HasThumbnail })
$notArchivedRows = [System.Collections.Generic.List[string]]::new()
foreach ($v in @($uPub.Videos + $uJoin.Videos + $uPlus.Videos + $noVideoFromScan | Sort-Object { if ($_.Date) { $_.Date } else { '9999-12-31' } }, { Get-VideoDisplayTitle $_ })) {
    $notArchivedRows.Add((Build-GapEntryRow $v 'not-archived' $previewFiles))
}
$notArchivedRowsStr = $notArchivedRows -join "`n"

$needsThumbRows = [System.Collections.Generic.List[string]]::new()
foreach ($v in @(
    $archivedPub + $archivedJoin + $archivedPlus | Where-Object { -not $_.HasThumbnail }
    $uPub.Videos + $uJoin.Videos + $uPlus.Videos | Where-Object { -not $_.HasThumbnail }
) | Sort-Object { if ($_.Date) { $_.Date } else { '9999-12-31' } }, { Get-VideoDisplayTitle $_ }) {
    $needsThumbRows.Add((Build-GapEntryRow $v 'needs-thumb' $previewFiles))
}
$needsThumbRowsStr = $needsThumbRows -join "`n"

$gapInitParts = @()
if ($totalNoThumb -gt 0)  { $gapInitParts += "$totalNoThumb need thumbnails" }
if ($totalNoDate -gt 0)   { $gapInitParts += "$totalNoDate need date" }
if ($totalMissing -gt 0)  { $gapInitParts += "$totalMissing not in archive" }
$gapInitCount = if ($gapInitParts.Count -gt 0) { $gapInitParts -join ' &bull; ' } else { 'No gaps in the archive' }
$dateSectionSub = if ($totalNoDate -gt 0) { " ($totalNoDate need date)" } else { '' }
$showGapSections = ($totalMissing -gt 0) -or ($totalNoThumb -gt 0)

$missingPart1 = @"
<!DOCTYPE html>
<html>
<head>
    <title>Storror Archive Gaps</title>
    <script>
    (function(){
        var t=localStorage.getItem('theme'), m=localStorage.getItem('contentMode')||'all';
        if(t==='light') document.documentElement.setAttribute('data-theme','light');
        document.documentElement.setAttribute('data-mode',m);
    })();
    </script>
    <style>
        *, *::before, *::after { box-sizing: border-box; }
        :root {
            --bg: #1d1f23; --panel: #272a30; --border: #363a43;
            --text: #c8cdd6; --text-strong: #dde1e8; --text-muted: #5a6070;
            --h1: #f0f0f0; --accent: #eafb53; --accent-text: #111;
            --toggle-bg: #272a30; --toggle-border: #363a43; --toggle-text: #c8cdd6;
            --badge-bg: #272a30; --badge-border: #363a43; --badge-text: #ccc; --badge-date: #555;
            --shadow: rgba(0,0,0,0.5); --row-hover: #21242a;
            --popup-bg: #1a1d22; --popup-border: #363a43; --popup-divider: #2a2d34; --popup-title: #c8cdd6;
            --join-badge-bg: #1a2a4a; --join-badge-text: #7aa5ff;
            --plus-badge-bg: #2e1d00; --plus-badge-text: #f5c842;
            --public-badge-bg: #2a2a10; --public-badge-text: #eafb53;
            --status-ok-bg: #1a3a1a; --status-ok-text: #a8e6a8;
            --status-miss-bg: #4a1818; --status-miss-text: #ffaaaa;
        }
        [data-mode="join"] { --accent: #7aa5ff; --accent-text: #0a1530; }
        [data-mode="plus"] { --accent: #f5c842; --accent-text: #1a0e00; }
        [data-theme="light"] {
            --bg: #f2f3f5; --panel: #fff; --border: #dde1e8;
            --text: #3a3f4a; --text-strong: #1d1f23; --text-muted: #8a919e;
            --h1: #1d1f23; --toggle-bg: #fff; --toggle-border: #dde1e8; --toggle-text: #3a3f4a;
            --badge-bg: #fff; --badge-border: #dde1e8; --badge-text: #444; --badge-date: #999;
            --shadow: rgba(0,0,0,0.15); --row-hover: #eef0f4;
            --popup-bg: #fff; --popup-border: #dde1e8; --popup-divider: #eee; --popup-title: #3a3f4a;
            --join-badge-bg: #dce8ff; --join-badge-text: #1a4acc;
            --plus-badge-bg: #fff0cc; --plus-badge-text: #7a4a00;
            --public-badge-bg: #f5f8d0; --public-badge-text: #3a3a00;
            --status-ok-bg: #d4edda; --status-ok-text: #155724;
            --status-miss-bg: #f8d7da; --status-miss-text: #721c24;
        }
        [data-theme="light"][data-mode="join"] { --accent: #3a6eee; --accent-text: #fff; }
        [data-theme="light"][data-mode="plus"] { --accent: #c47800; --accent-text: #fff; }
        html { transition: background 0.2s, color 0.2s; }
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', system-ui, sans-serif; margin: 0; padding: 20px 16px 60px; background: var(--bg); color: var(--text); min-height: 100vh; }
        h1 { text-align: center; margin: 28px 0 6px; font-size: 28px; font-weight: 700; letter-spacing: -0.5px; color: var(--h1); }
        h1 .accent { color: var(--accent); }
        [data-theme="light"] h1 .accent { background: #1d1f23; color: var(--accent); padding: 2px 12px 3px; border-radius: 6px; display: inline-block; }
        .theme-toggle { position: fixed; top: 68px; right: 18px; background: var(--toggle-bg); border: 1px solid var(--toggle-border); color: var(--toggle-text); font-size: 12px; font-family: inherit; padding: 6px 11px; border-radius: 6px; z-index: 1000; cursor: pointer; line-height: 1.7; transition: border-color 0.2s; }
        .theme-toggle:hover { border-color: var(--accent); }
$pageNavCss
$stickyHeaderCss
$helpCss
        .version-badge { position: fixed; top: 14px; right: 18px; background: var(--badge-bg); border: 1px solid var(--badge-border); color: var(--badge-text); font-size: 12px; padding: 6px 11px; border-radius: 6px; z-index: 1000; line-height: 1.7; text-align: right; font-variant-numeric: tabular-nums; }
        .version-badge span { display: block; color: var(--badge-date); font-size: 11px; }
        .total-count { text-align: center; font-size: 14px; color: var(--text-muted); margin-bottom: 14px; }
        .mode-wrap { display: flex; justify-content: center; margin: 0 0 20px; }
        .mode-toggle { display: inline-flex; background: var(--panel); border: 1px solid var(--border); border-radius: 9px; overflow: hidden; }
        .mode-btn { padding: 8px 18px; border: none; border-right: 1px solid var(--border); background: transparent; color: var(--text-muted); cursor: pointer; font-size: 13px; font-weight: 600; font-family: inherit; transition: background 0.15s, color 0.15s; white-space: nowrap; }
        .mode-btn:last-child { border-right: none; }
        .mode-btn.active { background: var(--accent); color: var(--accent-text); }
        .mode-btn:hover:not(.active) { color: var(--accent); }
        .section-wrap { display: flex; justify-content: center; margin: 0 0 16px; }
        .section-toggle { display: inline-flex; background: var(--panel); border: 1px solid var(--border); border-radius: 9px; overflow: hidden; }
        .section-btn { padding: 8px 16px; border: none; border-right: 1px solid var(--border); background: transparent; color: var(--text-muted); cursor: pointer; font-size: 13px; font-weight: 600; font-family: inherit; transition: background 0.15s, color 0.15s; white-space: nowrap; }
        .section-btn:last-child { border-right: none; }
        .section-btn.active { background: var(--text-strong); color: var(--bg); }
        [data-theme="light"] .section-btn.active { background: #1d1f23; color: #fff; }
        .section-btn:hover:not(.active) { color: var(--accent); }
        .gap-section { max-width: 1100px; margin: 0 auto 28px; }
        .gap-section.hidden { display: none; }
        .section-label { font-size: 13px; font-weight: 700; letter-spacing: 0.04em; text-transform: uppercase; color: var(--text-muted); margin: 0 0 8px 4px; }
        .section-label .count { font-weight: 400; opacity: 0.75; }
        .list-wrap { border: 1px solid var(--border); border-radius: 10px; overflow: hidden; }
        .list-header { display: flex; align-items: center; gap: 0; padding: 8px 16px; background: var(--panel); border-bottom: 2px solid var(--border); font-size: 11px; font-weight: 700; letter-spacing: 0.06em; text-transform: uppercase; color: var(--text-muted); }
        .list-header .h-date  { width: 110px; flex-shrink: 0; }
        .list-header .h-title { flex: 1; }
        .list-header .h-meta  { width: 168px; flex-shrink: 0; text-align: right; padding-right: 28px; }
        .list-header .h-status { width: 80px; flex-shrink: 0; text-align: center; padding-left: 8px; }
        .list-header .h-type   { width: 88px; flex-shrink: 0; text-align: center; }
        .entry { display: flex; align-items: center; padding: 11px 16px; border-bottom: 1px solid var(--border); cursor: default; transition: background 0.12s; }
        .entry:last-child { border-bottom: none; }
        .entry:hover { background: var(--row-hover); }
        .entry.hidden { display: none; }
        .e-date  { width: 110px; flex-shrink: 0; font-family: 'SF Mono','Consolas',monospace; font-size: 12px; color: var(--text-muted); }
        .e-title { flex: 1; font-size: 13px; color: var(--text-strong); padding-right: 16px; min-width: 0; }
        .e-meta  { width: 168px; flex-shrink: 0; text-align: right; padding-right: 28px; display: flex; align-items: center; justify-content: flex-end; gap: 8px; }
        .e-status { width: 80px; flex-shrink: 0; text-align: center; padding-left: 8px; }
        .e-type   { width: 88px; flex-shrink: 0; text-align: center; }
        .status-pill { display: inline-block; font-size: 10px; font-weight: 700; padding: 2px 8px; border-radius: 4px; letter-spacing: 0.04em; vertical-align: middle; line-height: 1.3; min-width: 28px; text-align: center; }
        .status-yes { background: var(--status-ok-bg); color: var(--status-ok-text); }
        .status-no { background: var(--status-miss-bg); color: var(--status-miss-text); }
        .status-missing { background: var(--status-miss-bg); color: var(--status-miss-text); }
        .yt-id   { font-family: 'SF Mono','Consolas',monospace; font-size: 12px; color: var(--text-muted); text-decoration: none; }
        .yt-id:not(.no-link):hover { color: var(--accent); }
        .no-link { color: var(--text-muted); }
        .wb-btn  { font-size: 14px; text-decoration: none; opacity: 0.55; transition: opacity 0.15s; }
        .wb-btn:hover { opacity: 1; }
        .type-badge { display: inline-block; font-size: 10px; font-weight: 700; padding: 1px 6px; border-radius: 4px; letter-spacing: 0.06em; text-transform: uppercase; vertical-align: middle; }
        .public-badge { background: var(--public-badge-bg); color: var(--public-badge-text); }
        .join-badge { background: var(--join-badge-bg); color: var(--join-badge-text); }
        .plus-badge { background: var(--plus-badge-bg); color: var(--plus-badge-text); }
        .row-badge { display: inline-block; font-size: 10px; font-weight: 700; padding: 1px 6px; border-radius: 4px; margin-left: 6px; letter-spacing: 0.06em; text-transform: uppercase; vertical-align: middle; }
        .needs-date-badge { background: #2a2840; color: #a8a0d0; }
        [data-theme="light"] .needs-date-badge { background: #e8e4f8; color: #4a4080; }
        .not-archived-badge { background: #7a2020; color: #ffaaaa; }
        [data-theme="light"] .not-archived-badge { background: #f8d7da; color: #721c24; }
        .section-label .count-sub { font-weight: 400; opacity: 0.75; text-transform: none; letter-spacing: normal; }
        #popup { position: fixed; display: none; z-index: 2000; background: var(--popup-bg); border: 1px solid var(--popup-border); border-radius: 10px; padding: 10px; width: min(240px, calc(100vw - 20px)); box-shadow: 0 8px 32px var(--shadow); pointer-events: none; }
        #popup.popup-large { width: min(560px, calc(100vw - 20px)); }
        #popup img { width: 100%; border-radius: 5px; display: block; }
        #popup img + img { margin-top: 6px; }
        #popup .popup-title { font-size: 12px; color: var(--popup-title); margin-top: 7px; line-height: 1.4; }
        #popup .popup-badges { margin-top: 5px; }
        #popup .popup-badge { display: inline-block; font-size: 9px; font-weight: 700; padding: 1px 5px; border-radius: 3px; margin-right: 4px; letter-spacing: 0.06em; text-transform: uppercase; }
        #popup .popup-badge.missing { background: #7a2020; color: #ffaaaa; }
        #popup .popup-badge.nothumb { background: #4a3410; color: #f0c060; }
        #popup .popup-badge.needsdate { background: #2a2840; color: #a8a0d0; }
        [data-theme="light"] #popup .popup-badge.nothumb { background: #fff3cd; color: #856404; }
        [data-theme="light"] #popup .popup-badge.needsdate { background: #e8e4f8; color: #4a4080; }
        .empty-msg { text-align: center; padding: 32px 16px; color: var(--text-muted); font-size: 14px; }
        .page-empty { text-align: center; padding: 48px 16px; color: var(--text-muted); font-size: 15px; }
    </style>
</head>
<body>
    <div class="version-badge">$version<span>$currentDate</span></div>
    <button class="theme-toggle" id="theme-toggle" onclick="toggleTheme()">&#9728; Light</button>
$helpBtnHtml
$(Get-PageNavHtml 'gaps')
    <header class="page-header">
    <h1>Storror <span class="accent">Archive Gaps</span></h1>
    <p class="total-count" id="count-display">$gapInitCount</p>
    <div class="section-wrap">
        <div class="section-toggle">
            <button class="section-btn" data-section="both" onclick="switchSection('both')">Both</button>
            <button class="section-btn" data-section="not-archived" onclick="switchSection('not-archived')">Not in archive</button>
            <button class="section-btn" data-section="needs-thumb" onclick="switchSection('needs-thumb')">Needs thumbnail</button>
        </div>
    </div>
    <div class="mode-wrap">
        <div class="mode-toggle">
            <button class="mode-btn" data-mode="all"    onclick="switchMode('all')">All</button>
            <button class="mode-btn" data-mode="public" onclick="switchMode('public')">Public</button>
            <button class="mode-btn" data-mode="join"   onclick="switchMode('join')">Join</button>
            <button class="mode-btn" data-mode="plus"   onclick="switchMode('plus')">Storror+</button>
        </div>
    </div>
    </header>
"@

if ($showGapSections) {
    $missingPart1 += @"

    <div class="gap-section" id="section-not-archived">
        <div class="section-label">Not in archive <span class="count" id="miss-section-count">($totalMissing)</span></div>
        <div class="list-wrap">
        <div class="list-header"><span class="h-date">Date</span><span class="h-title">Title</span><span class="h-meta">Link / ID</span><span class="h-status">Thumbnail</span><span class="h-type">Type</span></div>
"@
    if ($notArchivedRows.Count -gt 0) {
        $missingPart1 += $notArchivedRowsStr + "`n"
    } else {
        $missingPart1 += "<div class='empty-msg section-empty'>No known videos missing from the archive.</div>`n"
    }
    $missingPart1 += @"
        </div>
    </div>

    <div class="gap-section" id="section-needs-thumb">
        <div class="section-label">Needs thumbnail <span class="count" id="thumb-section-count">($totalNoThumb)</span><span class="count-sub" id="date-section-sub">$dateSectionSub</span></div>
        <div class="list-wrap">
        <div class="list-header"><span class="h-date">Date</span><span class="h-title">Title</span><span class="h-meta">Link / ID</span><span class="h-status">Preview</span><span class="h-type">Type</span></div>
"@
    if ($needsThumbRows.Count -gt 0) {
        $missingPart1 += $needsThumbRowsStr + "`n"
    } else {
        $missingPart1 += '<div class=''empty-msg section-empty''>No videos need thumbnails. Add [no-thumbnail] markers for archived videos, thumb files for unarchived JSON entries, or YYYY-MM-DD - Title [no-video].jpg when you have a thumb but not the video.</div>' + "`n"
    }
    $missingPart1 += @"
        </div>
    </div>
"@
} else {
    $missingPart1 += "<div class='page-empty'>No gaps in the archive. Everything is archived with thumbnails.</div>`n"
}

$missingPart1 += @"
"@

$missingPart2 = @"
    <div id="popup"></div>
$helpModalHtml
<script>
var GAP_COUNTS = {missPub:$cntMissPub,missJoin:$cntMissJoin,missPlus:$cntMissPlus,thumbPub:$noThumbPub,thumbJoin:$noThumbJoin,thumbPlus:$noThumbPlus,datePub:$noDatePub,dateJoin:$noDateJoin,datePlus:$noDatePlus};
var currentMode = localStorage.getItem('contentMode') || 'all';
var currentSection = localStorage.getItem('gapSection') || 'both';
"@

$missingPart3 = @'

function toggleTheme() {
    var el = document.documentElement, btn = document.getElementById('theme-toggle');
    var isLight = el.getAttribute('data-theme') === 'light';
    if (isLight) { el.removeAttribute('data-theme'); btn.textContent = '\u2600 Light'; localStorage.setItem('theme','dark'); }
    else { el.setAttribute('data-theme','light'); btn.textContent = '\u263e Dark'; localStorage.setItem('theme','light'); }
}

function switchMode(newMode) {
    if (newMode === currentMode) return;
    applyMode(newMode);
}

function switchSection(sec) {
    currentSection = sec;
    localStorage.setItem('gapSection', sec);
    var btns = document.getElementsByClassName('section-btn');
    for (var i = 0; i < btns.length; i++) {
        btns[i].classList.toggle('active', btns[i].getAttribute('data-section') === sec);
    }
    var na = document.getElementById('section-not-archived');
    var nt = document.getElementById('section-needs-thumb');
    if (na) na.classList.toggle('hidden', sec === 'needs-thumb');
    if (nt) nt.classList.toggle('hidden', sec === 'not-archived');
    filterEntries();
}

function applyMode(mode) {
    currentMode = mode;
    document.documentElement.setAttribute('data-mode', mode);
    localStorage.setItem('contentMode', mode);
    var btns = document.getElementsByClassName('mode-btn');
    for (var i = 0; i < btns.length; i++) {
        btns[i].classList.toggle('active', btns[i].getAttribute('data-mode') === mode);
    }
    updateCountDisplay();
    filterEntries();
}

function updateCountDisplay() {
    var el = document.getElementById('count-display');
    if (!el) return;
    var m = currentMode;
    var miss = m === 'all' ? GAP_COUNTS.missPub + GAP_COUNTS.missJoin + GAP_COUNTS.missPlus
             : m === 'public' ? GAP_COUNTS.missPub : m === 'join' ? GAP_COUNTS.missJoin : GAP_COUNTS.missPlus;
    var thumb = m === 'all' ? GAP_COUNTS.thumbPub + GAP_COUNTS.thumbJoin + GAP_COUNTS.thumbPlus
              : m === 'public' ? GAP_COUNTS.thumbPub : m === 'join' ? GAP_COUNTS.thumbJoin : GAP_COUNTS.thumbPlus;
    var date = m === 'all' ? GAP_COUNTS.datePub + GAP_COUNTS.dateJoin + GAP_COUNTS.datePlus
             : m === 'public' ? GAP_COUNTS.datePub : m === 'join' ? GAP_COUNTS.dateJoin : GAP_COUNTS.datePlus;
    var parts = [];
    if (thumb > 0) parts.push(thumb + ' need thumbnails');
    if (date > 0)  parts.push(date + ' need date');
    if (miss > 0)  parts.push(miss + ' not in archive');
    el.innerHTML = parts.length > 0 ? parts.join(' &bull; ') : 'No gaps in this category';
    updateSectionLabels(miss, thumb, date);
}

function updateSectionLabels(miss, thumb, date) {
    var mc = document.getElementById('miss-section-count');
    var tc = document.getElementById('thumb-section-count');
    var ds = document.getElementById('date-section-sub');
    if (mc) mc.textContent = '(' + miss + ')';
    if (tc) tc.textContent = '(' + thumb + ')';
    if (ds) ds.textContent = date > 0 ? ' (' + date + ' need date)' : '';
}

function filterEntries() {
    var entries = document.getElementsByClassName('entry');
    for (var i = 0; i < entries.length; i++) {
        var e = entries[i];
        var type = e.getAttribute('data-type') || 'public';
        var sec = e.getAttribute('data-section') || '';
        var typeOk = (currentMode === 'all') || (type === currentMode);
        var secOk = (currentSection === 'both') || (sec === currentSection);
        e.classList.toggle('hidden', !(typeOk && secOk));
    }
    ['section-not-archived', 'section-needs-thumb'].forEach(function(id) {
        var block = document.getElementById(id);
        if (!block || block.classList.contains('hidden')) return;
        var vis = block.querySelectorAll('.entry:not(.hidden)').length;
        var empties = block.querySelectorAll('.section-empty');
        for (var j = 0; j < empties.length; j++) {
            empties[j].style.display = vis === 0 ? '' : 'none';
        }
    });
}

(function() {
    var popup  = document.getElementById('popup');
    var hideTimer = null;
    function esc(s) {
        if (!s) return '';
        return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
    }
    window.SP = function(e, el) {
        clearTimeout(hideTimer);
        var sec = el.getAttribute('data-section') || '';
        var previewRaw = el.getAttribute('data-preview') || '';
        var previews = previewRaw ? previewRaw.split('|') : [];
        var thumb = el.getAttribute('data-thumb');
        var title = el.getAttribute('data-title');
        var yt    = el.getAttribute('data-yt');
        var sp    = el.getAttribute('data-sp');
        var link  = yt || sp;
        var useLarge = (sec === 'needs-thumb' && previews.length > 0);
        popup.classList.toggle('popup-large', useLarge);
        var imgHtml = '';
        if (previews.length > 0) {
            for (var pi = 0; pi < previews.length; pi++) {
                imgHtml += '<img src="' + esc(previews[pi]) + '" alt="">';
            }
        } else {
            imgHtml = '<img src="' + esc(thumb) + '" alt="">';
        }
        var wrapped = link ? '<a href="' + esc(link) + '" target="_blank" rel="noopener" style="pointer-events:auto">' + imgHtml + '</a>' : imgHtml;
        var badge = el.getAttribute('data-badge') || 'Not archived';
        var badgeCls = badge === 'Needs thumbnail' ? 'nothumb' : 'missing';
        var badges = '<span class="popup-badge ' + badgeCls + '">' + esc(badge) + '</span>';
        if (el.getAttribute('data-not-archived') === '1' && badge !== 'Not archived') {
            badges += '<span class="popup-badge missing">Not archived</span>';
        }
        if (el.getAttribute('data-needs-thumb') === '1') {
            badges += '<span class="popup-badge nothumb">Needs thumbnail</span>';
        }
        if (el.getAttribute('data-needs-date') === '1') {
            badges += '<span class="popup-badge needsdate">Needs date</span>';
        }
        popup.innerHTML = wrapped + '<div class="popup-title">' + esc(title) + '</div><div class="popup-badges">' + badges + '</div>';
        popup.style.display = 'block';
        requestAnimationFrame(function() {
            var r = el.getBoundingClientRect();
            var pw = popup.offsetWidth, ph = popup.offsetHeight;
            var left = r.right + 12;
            if (left + pw > window.innerWidth - 10) left = r.left - pw - 12;
            var top = r.top;
            if (top + ph > window.innerHeight - 10) top = window.innerHeight - ph - 10;
            popup.style.left = Math.max(10, left) + 'px';
            popup.style.top  = Math.max(10, top)  + 'px';
        });
    };
    window.SH = function() {
        hideTimer = setTimeout(function() { popup.style.display = 'none'; }, 150);
    };

    var btn = document.getElementById('theme-toggle');
    if (localStorage.getItem('theme') === 'light') btn.textContent = '\u263e Dark';
    switchSection(currentSection);
    applyMode(currentMode);
})();
'@

$missingHtml = $missingPart1 + $missingPart2 + $missingPart3 + $helpModalJs + @'
</script>
</body>
</html>
'@
$missingHtml | Out-File -Encoding UTF8 $missingOutput
Write-Host "Missing-Videos.html created!" -ForegroundColor Magenta


Write-Host ""
Write-Host "Open Gallery:        $galleryOutput"   -ForegroundColor Cyan
Write-Host "Open Calendar:       $calendarOutput"  -ForegroundColor Cyan
Write-Host "Open Video List:     $listOutput"       -ForegroundColor Cyan
Write-Host "Open Archive Gaps:   $missingOutput"   -ForegroundColor Cyan
Write-Host ""
Write-Host "No-thumbnail naming: YYYY-MM-DD - Title [id][no-thumbnail].png  (date optional but needed for calendar)" -ForegroundColor DarkGray
Write-Host "No-video naming:     YYYY-MM-DD - Title [no-video].jpg  (real thumb, video not in archive; works in Thumbnails-Plus too)" -ForegroundColor DarkGray
Write-Host "Local video naming:  same stem as thumbnail in Videos\Public | Join | Storror+  (e.g. .mp4)" -ForegroundColor DarkGray
Write-Host ""
Write-Host "Premium folder paths (create these when ready):" -ForegroundColor DarkGray
Write-Host "  Join thumbnails: $thumbFolderJoin"   -ForegroundColor DarkGray
Write-Host "  Plus thumbnails: $thumbFolderPlus"   -ForegroundColor DarkGray
Write-Host "  Join unarchived: $assetsFolder\unarchived-join.json" -ForegroundColor DarkGray
Write-Host "  Plus unarchived: $assetsFolder\unarchived-plus.json" -ForegroundColor DarkGray
Write-Host "  Preview thumbs:  $thumbFolderPreview" -ForegroundColor DarkGray
Write-Host "  Local videos:    $videosPublic" -ForegroundColor DarkGray
Write-Host "                   $videosJoin" -ForegroundColor DarkGray
Write-Host "                   $videosPlus" -ForegroundColor DarkGray
