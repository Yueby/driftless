# Builds release notes from the commit subjects between two refs.
#
#   .\scripts\release-notes.ps1 -To v1.2.0 -OutFile notes.md
#
# -From defaults to the tag before -To (or the first commit when there is none).
# Subjects starting with feat:/fix:/perf: are grouped under that heading; subjects without a
# prefix are sorted by their first word (Fix..., Add...), everything else lands under "Other".
param(
    [string]$From = '',
    [string]$To = 'HEAD',
    [string]$OutFile = '',
    [string]$Repository = $env:GITHUB_REPOSITORY
)

$ErrorActionPreference = 'Stop'

if (-not $From) {
    # Windows PowerShell 5.1 turns native stderr into a terminating error under 'Stop'.
    $ErrorActionPreference = 'Continue'
    $previous = git describe --tags --abbrev=0 "$To^" 2>$null
    $describeFailed = $LASTEXITCODE -ne 0
    $ErrorActionPreference = 'Stop'
    if (-not $describeFailed -and $previous) { $From = $previous.Trim() }
}
$range = if ($From) { "$From..$To" } else { $To }
$subjects = @(git log $range --no-merges --pretty=format:%s)
if ($LASTEXITCODE -ne 0) { throw "git log $range failed" }

# Heading order is also the output order.
$groups = [ordered]@{
    'Features'     = @()
    'Fixes'        = @()
    'Improvements' = @()
    'Other'        = @()
}

function Get-Group([string]$subject) {
    if ($subject -match '^(?<type>[a-z]+)(\([^)]*\))?!?:\s*(?<text>.+)$') {
        $text = $Matches.text
        switch ($Matches.type) {
            'feat'     { return @('Features', $text) }
            'fix'      { return @('Fixes', $text) }
            'perf'     { return @('Improvements', $text) }
            'refactor' { return @('Improvements', $text) }
            default    { return @('Other', $text) }
        }
    }
    switch -Regex ($subject) {
        '^(Add|Support|Show|Start|Introduce|Allow|Enable)\b' { return @('Features', $subject) }
        '^(Fix|Repair|Handle|Stop|Retry|Prevent)\b'           { return @('Fixes', $subject) }
        '^(Improve|Limit|Reduce|Speed|Raise|Run|Tune|Use)\b'  { return @('Improvements', $subject) }
        default                                               { return @('Other', $subject) }
    }
}

foreach ($subject in $subjects) {
    $subject = $subject.Trim()
    if (-not $subject) { continue }
    $group, $text = Get-Group $subject
    # Release housekeeping is noise in user-facing notes.
    if ($text -match '^(Release|Bump version|Initial commit)\b') { continue }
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
    $lines.Add('No user-visible changes were recorded for this release.')
    $lines.Add('')
}
if ($From -and $Repository) {
    $lines.Add("**Full changelog**: https://github.com/$Repository/compare/$From...$To")
}

$text = ($lines -join "`n").TrimEnd() + "`n"
if ($OutFile) {
    [System.IO.File]::WriteAllText($OutFile, $text, [System.Text.UTF8Encoding]::new($false))
} else {
    $text
}
