param([switch]$Restart,[ValidatePattern('^[A-Za-z0-9_-]{1,64}$')][string]$ProfileName='galaxy')
$ErrorActionPreference='Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class GalaxyMaintenanceCredential {
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
 public struct Credential {
  public UInt32 Flags,Type;
  public string TargetName,Comment;
  public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
  public UInt32 CredentialBlobSize;
  public IntPtr CredentialBlob;
  public UInt32 Persist,AttributeCount;
  public IntPtr Attributes;
  public string TargetAlias,UserName;
 }
 [DllImport("advapi32.dll",EntryPoint="CredReadW",CharSet=CharSet.Unicode,SetLastError=true)]
 public static extern bool Read(string target,UInt32 type,UInt32 flags,out IntPtr credential);
 [DllImport("advapi32.dll")] public static extern void CredFree(IntPtr credential);
}
'@
$pointer=[IntPtr]::Zero
try {
 if(-not [GalaxyMaintenanceCredential]::Read(('Supabase CLI:'+$ProfileName),1,0,[ref]$pointer)){throw 'CLI_CREDENTIAL_UNAVAILABLE'}
 $credential=[Runtime.InteropServices.Marshal]::PtrToStructure($pointer,[type][GalaxyMaintenanceCredential+Credential])
 $bytes=New-Object byte[] $credential.CredentialBlobSize
 [Runtime.InteropServices.Marshal]::Copy($credential.CredentialBlob,$bytes,0,$bytes.Length)
 $accessToken=if($bytes.Length -gt 2 -and $bytes[1] -eq 0){[Text.Encoding]::Unicode.GetString($bytes)}else{[Text.Encoding]::UTF8.GetString($bytes)}
 if($accessToken -notmatch '^[A-Za-z0-9_.-]{32,512}$'){throw 'INVALID_CLI_CREDENTIAL_FORMAT'}
 $headers=@{Authorization='Bearer '+$accessToken}
 $projectRef='xdsqtuubsptpzwadecha'
 $endpoint='https://api.supabase.com/v1/projects/'+$projectRef
 $project=Invoke-RestMethod -Uri $endpoint -Method Get -Headers $headers -TimeoutSec 20
 if($project.id -ne $projectRef){throw 'PROJECT_MISMATCH'}
 @{project=$project.id;status=$project.status;restartRequested=$false}|ConvertTo-Json -Compress
 if($Restart){
  if($project.status -ne 'ACTIVE_HEALTHY'){throw 'PROJECT_NOT_READY_FOR_RESTART'}
  $reply=Invoke-WebRequest -Uri ($endpoint+'/restart') -Method Post -Headers $headers -ContentType 'application/json' -Body '{}' -TimeoutSec 40 -UseBasicParsing
  @{project=$projectRef;restartRequested=$true;httpStatus=[int]$reply.StatusCode}|ConvertTo-Json -Compress
 }
}catch{
 if($_.Exception.Response){@{failed=$true;httpStatus=[int]$_.Exception.Response.StatusCode}|ConvertTo-Json -Compress}
 else{@{failed=$true;reason='MAINTENANCE_API_CHECK_FAILED'}|ConvertTo-Json -Compress}
 exit 1
}finally{
 if($pointer -ne [IntPtr]::Zero){[GalaxyMaintenanceCredential]::CredFree($pointer)}
 $accessToken=$null;$headers=$null;$credential=$null
 if($bytes){[Array]::Clear($bytes,0,$bytes.Length)}
}
