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

  & (Join-Path $PSScriptRoot 'verify-release-download.ps1') -ManifestPath (Join-Path $repoRoot 'distribution-site\release.json')

  $siteCommit = git subtree split --prefix=distribution-site HEAD
  if ($LASTEXITCODE -ne 0 -or -not $siteCommit) {
    throw 'Could not create the isolated download page revision.'
  }

  git fetch --no-tags origin refs/heads/gh-pages
  if ($LASTEXITCODE -ne 0) {
    throw 'Could not inspect the published download page history.'
  }
  $publishedCommit = git rev-parse FETCH_HEAD
  if ($LASTEXITCODE -ne 0 -or -not $publishedCommit) {
    throw 'Could not identify the published download page revision.'
  }

  git merge-base --is-ancestor $publishedCommit $siteCommit
  if ($LASTEXITCODE -ne 0) {
    $siteTree = git rev-parse "$siteCommit^{tree}"
    if ($LASTEXITCODE -ne 0 -or -not $siteTree) {
      throw 'Could not inspect the download page contents.'
    }
    $siteCommit = git commit-tree $siteTree -p $publishedCommit -m 'Publish StudyShift download page'
    if ($LASTEXITCODE -ne 0 -or -not $siteCommit) {
      throw 'Could not preserve the published page history.'
    }
  }

  git push origin "${siteCommit}:refs/heads/gh-pages"
  if ($LASTEXITCODE -ne 0) { throw 'Could not publish the download page branch.' }
  Write-Output "Published the committed distribution-site folder as $siteCommit."
} finally {
  Pop-Location
}
