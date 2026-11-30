# Builds release notes from the commit subjects between two refs.
#
#   .\scripts\release-notes.ps1 -To v1.2.0 -OutFile notes.md
#
# -From defaults to the tag before -To (or the first commit when there is none).
# Subjects starting with feat:/fix:/perf: are grouped under that heading; subjects without a
# prefix are sorted by their first word (Fix..., Add...), everything else lands under "其他".
param(
    [string]$From = '',
    [string]$To = 'HEAD',
    [string]$OutFile = '',
    [string]$Repository = $env:GITHUB_REPOSITORY
)

$ErrorActionPreference = 'Stop'

if (-not $From) {
    $previous = git describe --tags --abbrev=0 "$To^" 2>$null
    if ($LASTEXITCODE -eq 0 -and $previous) { $From = $previous.Trim() }
}
$range = if ($From) { "$From..$To" } else { $To }
$subjects = @(git log $range --no-merges --pretty=format:%s)
if ($LASTEXITCODE -ne 0) { throw "git log $range failed" }

# Heading order is also the output order.
$groups = [ordered]@{
    '新功能' = @()
    '修复'   = @()
    '优化'   = @()
    '其他'   = @()
}

function Get-Group([string]$subject) {
    if ($subject -match '^(?<type>[a-z]+)(\([^)]*\))?!?:\s*(?<text>.+)$') {
        $text = $Matches.text
        switch ($Matches.type) {
            'feat'     { return @('新功能', $text) }
            'fix'      { return @('修复', $text) }
            'perf'     { return @('优化', $text) }
            'refactor' { return @('优化', $text) }
            default    { return @('其他', $text) }
        }
    }
    switch -Regex ($subject) {
        '^(Add|Support|Show|Start|Introduce|Allow|Enable)\b' { return @('新功能', $subject) }
        '^(Fix|Repair|Handle|Stop|Retry|Prevent)\b'           { return @('修复', $subject) }
        '^(Improve|Limit|Reduce|Speed|Raise|Run|Tune|Use)\b'  { return @('优化', $subject) }
        default                                               { return @('其他', $subject) }
    }
}

foreach ($subject in $subjects) {
    $subject = $subject.Trim()
    if (-not $subject) { continue }
    $group, $text = Get-Group $subject
    # Release housekeeping is noise in user-facing notes.
    if ($text -match '^(Release|Bump version)\b') { continue }
    $groups[$group] += $text
}

$lines = New-Object System.Collections.Generic.List[string]
foreach ($name in $groups.Keys) {
    if ($groups[$name].Count -eq 0) { continue }
    $lines.Add("## $name")
    foreach ($item in $groups[$name]) { $lines.Add("- $item") }
    $lines.Add('')
}
if ($lines.Count -eq 0) {
    $lines.Add('这个版本没有记录到用户可见的变更。')
    $lines.Add('')
}
if ($From -and $Repository) {
    $lines.Add("**完整变更**：https://github.com/$Repository/compare/$From...$To")
}

$text = ($lines -join "`n").TrimEnd() + "`n"
if ($OutFile) {
    [System.IO.File]::WriteAllText($OutFile, $text, [System.Text.UTF8Encoding]::new($false))
} else {
    $text
}
