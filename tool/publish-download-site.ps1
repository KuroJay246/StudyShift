Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot '..')
Push-Location $repoRoot
try {
  $branch = git branch --show-current
  if ($LASTEXITCODE -ne 0 -or $branch -ne 'main') {
    throw 'Publish from the verified main branch.'
  }

  $siteChanges = git status --porcelain -- distribution-site
  if ($LASTEXITCODE -ne 0) { throw 'Could not inspect the download page source.' }
  if ($siteChanges) {
    throw 'Commit the verified download page changes before publishing.'
  }

  $siteCommit = git subtree split --prefix=distribution-site HEAD
  if ($LASTEXITCODE -ne 0 -or -not $siteCommit) {
    throw 'Could not create the isolated download page revision.'
  }

  git push origin "${siteCommit}:refs/heads/gh-pages"
  if ($LASTEXITCODE -ne 0) { throw 'Could not publish the download page branch.' }
  Write-Output "Published the committed distribution-site folder as $siteCommit."
} finally {
  Pop-Location
}
