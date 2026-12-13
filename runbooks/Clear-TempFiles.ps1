param([object]$WebhookData)

Connect-AzAccount -Identity | Out-Null
$alert = ($WebhookData.RequestBody | ConvertFrom-Json).data.essentials
if ($alert.monitorCondition -ne 'Fired') { Write-Output 'Resolved notice, nothing to do'; return }

$cleanup = @'
$before = (Get-PSDrive C).Free
Remove-Item "$env:windir\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item "$env:windir\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
$after = (Get-PSDrive C).Free
"Freed {0:N1} GB" -f (($after - $before) / 1GB)
'@

foreach ($id in $alert.alertTargetIDs) {
    $p = $id -split '/'
    $result = Invoke-AzVMRunCommand -ResourceGroupName $p[4] -VMName $p[8] `
        -CommandId RunPowerShellScript -ScriptString $cleanup
    Write-Output "$($p[8]): $($result.Value[0].Message)"
}