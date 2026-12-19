# Lists agent worktrees that can go: idle, clean, and their branch merged into origin/main or its PR merged or closed.
# Each worktree holds its own .godot import cache, so stale ones cost disk and slow searches.
# Dry run by default; -Apply removes them. Never touches the main checkout, branches with an open PR, or trees with
# changes other than regenerated .import metadata.
[CmdletBinding()]
param(
    [switch]$Apply,
    # A new ticket or a running reviewer sits on a main commit with no changes yet; recent ones stay.
    [int]$MinIdleHours = 24
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$repo = 'qdderuiter/planet-colony-survivor'

git -C $root fetch --quiet origin main
if ($LASTEXITCODE -ne 0) { throw 'Fetch failed. Check GitHub access.' }

# One call for every PR state; a branch with several PRs counts as open if any is open.
$prState = @{}
$prs = gh pr list --repo $repo --state all --limit 1000 --json headRefName,state | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'Check GitHub CLI access.' }
foreach ($pr in $prs) {
    if ($prState[$pr.headRefName] -ne 'OPEN') { $prState[$pr.headRefName] = $pr.state }
}

# Porcelain output: blocks of "worktree <path>", "HEAD <sha>", "branch refs/heads/<name>" or "detached".
$worktrees = @()
$current = $null
foreach ($line in (git -C $root worktree list --porcelain)) {
    if ($line -like 'worktree *') { $current = @{ Path = $line.Substring(9); Branch = '' }; $worktrees += $current }
    elseif ($line -like 'branch refs/heads/*') { $current.Branch = $line.Substring(18) }
}

$removable = @()
# git lists the main checkout first.
foreach ($wt in ($worktrees | Select-Object -Skip 1)) {
    if (-not (Test-Path -LiteralPath $wt.Path)) { continue }
    # Last checkout or commit in this worktree, from its own HEAD reflog (Unix seconds).
    $lastMove = git -C $wt.Path reflog -1 --format=%ct HEAD
    if ($lastMove -and [DateTimeOffset]::FromUnixTimeSeconds([long]$lastMove) -gt [DateTimeOffset]::UtcNow.AddHours(-$MinIdleHours)) { continue }
    # A fresh import rewrites .import files; anything else (edits, untracked files) is someone's work.
    $changes = @(git -C $wt.Path status --porcelain)
    $real = @($changes | Where-Object { $_ -notmatch '^ M .*\.import$' })
    if ($real.Count -gt 0) { continue }
    $branch = $wt.Branch
    $reason = $null
    if ($branch -and $prState[$branch] -eq 'OPEN') { continue }
    if ($branch -and $prState[$branch] -in 'MERGED', 'CLOSED') { $reason = "PR $($prState[$branch].ToLower())" }
    else {
        git -C $root merge-base --is-ancestor $(if ($branch) { $branch } else { git -C $wt.Path rev-parse HEAD }) origin/main
        if ($LASTEXITCODE -eq 0) { $reason = 'in origin/main' }
    }
    if ($reason) { $removable += [pscustomobject]@{ Path = $wt.Path; Branch = $(if ($branch) { $branch } else { '(detached)' }); Reason = $reason; ImportOnly = $changes.Count -gt 0 } }
}

if (-not $removable) { Write-Output 'No removable worktrees.'; return }
$removable | Format-Table Path, Branch, Reason -AutoSize | Out-String -Width 200 | Write-Output
if (-not $Apply) { Write-Output "$($removable.Count) removable. Run again with -Apply to remove them."; return }
foreach ($wt in $removable) {
    # --force only discards the .import churn checked above.
    if ($wt.ImportOnly) { git -C $root worktree remove --force $wt.Path } else { git -C $root worktree remove $wt.Path }
    if ($LASTEXITCODE -ne 0) { Write-Warning "Could not remove $($wt.Path); left in place." }
}
git -C $root worktree prune
Write-Output "Removed $($removable.Count) worktrees. Branches are kept; delete merged ones with git branch -d."
