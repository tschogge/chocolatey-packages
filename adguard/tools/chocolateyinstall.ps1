$ErrorActionPreference = 'Stop'
$toolsDir   = "$(Split-Path -parent $MyInvocation.MyCommand.Definition)"
$url64 = 'https://static.adguard.com/windows/setup64.msi'
$checksum64 = 'F6255D67C7DC11601C5AC2796B776F3F314D6389C116DC79F6A66FA09CDDDC20'
$url32 = 'https://static.adguard.com/windows/setup86.msi'
$checksum32 = '0B4F764DF84325BC384FE999F1DF81F293EA93E111233F35C930C7BC2A75F3B6'

$packageArgs = @{
  packageName   = $env:ChocolateyPackageName
  unzipLocation = $toolsDir
  fileType      = 'MSI'
  url           = $url32
  url64bit      = $url64

  softwareName  = 'adguard*'

  checksum      = $checksum32
  checksumType  = 'sha256'
  checksum64    = $checksum64
  checksumType64= 'sha256'

  silentArgs    = "/qn /norestart"
  validExitCodes= @(0, 3010, 1641)
}

Install-ChocolateyPackage @packageArgs