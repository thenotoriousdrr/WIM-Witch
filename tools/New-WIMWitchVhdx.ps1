# Applies a finished WIM to a new bootable VHDX for a Generation 2 Hyper-V VM.
# Run as administrator. Needs the Hyper-V PowerShell tools. Stops if the VHDX already exists.
$wim = 'E:\WIMWitch\CompletedWIMs\Win11 26H2 - Default Lang Test.wim'
$vhd = 'E:\VMs\WW-26H2-DefaultLang.vhdx'
$ErrorActionPreference = 'Stop'

New-Item (Split-Path $vhd) -ItemType Directory -Force | Out-Null
$disk = New-VHD -Path $vhd -SizeBytes 80GB -Dynamic | Mount-VHD -Passthru | Get-Disk
try {
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    $boot = New-Partition -DiskNumber $disk.Number -Size 300MB -AssignDriveLetter
    $boot | Format-Volume -FileSystem FAT32 -NewFileSystemLabel System -Confirm:$false | Out-Null
    $win = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter
    $win | Format-Volume -FileSystem NTFS -NewFileSystemLabel Windows -Confirm:$false | Out-Null
    Expand-WindowsImage -ImagePath $wim -Index 1 -ApplyPath "$($win.DriveLetter):\" | Out-Null
    bcdboot.exe "$($win.DriveLetter):\Windows" /s "$($boot.DriveLetter):" /f UEFI
    if ($LASTEXITCODE -ne 0) { throw "bcdboot failed with exit code $LASTEXITCODE" }
    $boot | Set-Partition -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
}
finally { Dismount-VHD -Path $vhd }
