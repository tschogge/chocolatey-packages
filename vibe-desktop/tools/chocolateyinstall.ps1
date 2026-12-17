$ErrorActionPreference = 'Stop'
$toolsDir   = "$(Split-Path -parent $MyInvocation.MyCommand.Definition)"
$url        = 'https://storage.googleapis.com/mistralai-ci-desktop-app/vibe-1.12.0-setup.exe'
$url64      = 'https://storage.googleapis.com/mistralai-ci-desktop-app/vibe-1.12.0-setup.exe'
$checksum   = '8081AE84BBDB0160EA625270369A7246A6F41CF9FAE51031C6EED35E839A679B'

$packageArgs = @{
  packageName   = $env:ChocolateyPackageName
  unzipLocation = $toolsDir
  fileType      = 'EXE'
  url           = $url
  url64bit      = $url64

  softwareName  = 'vibe-desktop*'

  checksum      = $checksum
  checksumType  = 'sha256' 
  checksum64    = $checksum
  checksumType64= 'sha256' 

  silentArgs    = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=`"$($env:TEMP)\$($packageName).$($env:chocolateyPackageVersion).Install.log`""
  validExitCodes= @(0)
}

Install-ChocolateyPackage @packageArgs 