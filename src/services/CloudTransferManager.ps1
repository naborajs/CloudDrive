Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'CacheFileSafety.ps1')

$onWindows = if ($null -ne (Get-Variable -Name 'IsWindows' -ValueOnly -ErrorAction SilentlyContinue)) {
    [bool](Get-Variable -Name 'IsWindows' -ValueOnly)
} else {
    [System.Environment]::OSVersion.Platform -ne [System.PlatformID]::Unix
}
if ($onWindows) {
    Add-Type -AssemblyName PresentationCore -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.Web.Extensions -ErrorAction SilentlyContinue
}

# Win32 Process Suspend and Resume for pause/resume transfer support
$ntdllDef = @"
using System;
using System.Runtime.InteropServices;
public static class Win32ProcessControl {
    [DllImport("ntdll.dll", SetLastError = true)]
    public static extern int NtSuspendProcess(IntPtr processHandle);

    [DllImport("ntdll.dll", SetLastError = true)]
    public static extern int NtResumeProcess(IntPtr processHandle);
}
"@
Add-Type -TypeDefinition $ntdllDef -ErrorAction SilentlyContinue

if (-not ([System.Management.Automation.PSTypeName]'NSCloudDrive.QueueFastIO').Type) {
    try {
        Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Web.Script.Serialization;

namespace NSCloudDrive
{
    public static class QueueFastIO
    {
        public static Dictionary<string, object> ReadAndValidateJson(string filePath)
        {
            if (!File.Exists(filePath)) return null;
            string json = File.ReadAllText(filePath, System.Text.Encoding.UTF8);
            if (string.IsNullOrWhiteSpace(json)) throw new IOException("State file is empty.");

            var serializer = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            object raw = serializer.DeserializeObject(json);
            Dictionary<string, object> dict = raw as Dictionary<string, object>;
            if (dict == null || !dict.ContainsKey("Jobs"))
            {
                throw new InvalidOperationException("State file has no Jobs collection.");
            }
            if (!(dict["Jobs"] is IList))
            {
                throw new InvalidOperationException("State file Jobs collection is not an array.");
            }
            if (dict.ContainsKey("Version"))
            {
                string v = Convert.ToString(dict["Version"]);
                if (v != "1.0" && v != "2.0")
                {
                    throw new InvalidOperationException(string.Format("Unsupported transfer-state schema version '{0}'.", v));
                }
            }
            return dict;
        }

        public static List<Hashtable> ParseJobsFromDictionary(Dictionary<string, object> dict)
        {
            if (dict == null || !dict.ContainsKey("Jobs")) return new List<Hashtable>(0);
            return ParseJobs(dict["Jobs"]);
        }

        public static List<Hashtable> ParseJobs(object jobsRaw)
        {
            if (jobsRaw == null) return new List<Hashtable>(0);
            IList jobsList = jobsRaw as IList;
            if (jobsList == null)
            {
                if (jobsRaw is IDictionary)
                {
                    jobsList = new ArrayList { jobsRaw };
                }
                else
                {
                    throw new InvalidOperationException("State file Jobs collection is not an array.");
                }
            }

            var result = new List<Hashtable>(jobsList.Count);
            foreach (object item in jobsList)
            {
                IDictionary j = item as IDictionary;
                if (j == null) continue;

                string jId = "";
                if (j.Contains("JobId") && j["JobId"] != null && !string.IsNullOrEmpty(Convert.ToString(j["JobId"])))
                    jId = Convert.ToString(j["JobId"]);
                else if (j.Contains("QueueId") && j["QueueId"] != null && !string.IsNullOrEmpty(Convert.ToString(j["QueueId"])))
                    jId = Convert.ToString(j["QueueId"]);
                else
                    throw new InvalidOperationException("Transfer record has no stable JobId or QueueId.");

                string qId = (j.Contains("QueueId") && j["QueueId"] != null && !string.IsNullOrEmpty(Convert.ToString(j["QueueId"]))) 
                    ? Convert.ToString(j["QueueId"]) : jId;

                Hashtable ht = new Hashtable(StringComparer.OrdinalIgnoreCase);
                foreach (DictionaryEntry de in j)
                {
                    ht[de.Key] = de.Value;
                }
                ht["JobId"] = jId;
                ht["QueueId"] = qId;

                NormalizeDate(ht, "NextRetryUtc");
                NormalizeDate(ht, "EnqueuedUtc");
                NormalizeDate(ht, "StartedUtc");
                NormalizeDate(ht, "CompletedUtc");
                NormalizeDate(ht, "LastProgressUtc");
                NormalizeDate(ht, "WorkerLeaseUtc");

                result.Add(Hashtable.Synchronized(ht));
            }
            return result;
        }

        private static void NormalizeDate(Hashtable ht, string key)
        {
            if (ht.ContainsKey(key) && ht[key] != null)
            {
                if (ht[key] is DateTime)
                {
                    ht[key] = ((DateTime)ht[key]).ToUniversalTime();
                    return;
                }
                string s = Convert.ToString(ht[key]);
                DateTime dt;
                if (!string.IsNullOrEmpty(s) && DateTime.TryParse(s, null, DateTimeStyles.RoundtripKind, out dt))
                {
                    ht[key] = dt.ToUniversalTime();
                }
                else
                {
                    ht[key] = (key == "NextRetryUtc") ? (object)DateTime.MinValue : null;
                }
            }
            else
            {
                ht[key] = (key == "NextRetryUtc") ? (object)DateTime.MinValue : null;
            }
        }

        public static string FastSerialize(object payload)
        {
            var serializer = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            return serializer.Serialize(payload);
        }

        public static void PruneBackups(string stateDir, string baseName, int keepCount)
        {
            try
            {
                if (!Directory.Exists(stateDir)) return;
                var di = new DirectoryInfo(stateDir);
                FileInfo[] files = di.GetFiles(baseName + ".bak.*");
                if (files.Length > keepCount)
                {
                    Array.Sort(files, (a, b) => b.LastWriteTimeUtc.CompareTo(a.LastWriteTimeUtc));
                    for (int i = keepCount; i < files.Length; i++)
                    {
                        try { files[i].Delete(); } catch { }
                    }
                }
            }
            catch { }
        }
    }
}
"@ -ReferencedAssemblies "System.Web.Extensions.dll" -Language CSharp -ErrorAction SilentlyContinue
    } catch { }
}

. (Join-Path $PSScriptRoot '..\models\ConnectionState.ps1')
. (Join-Path $PSScriptRoot '..\providers\ProviderContract.ps1')
. (Join-Path $PSScriptRoot '..\providers\TeraBoxProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\GoogleDriveProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\VpsProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\ProtonDriveProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\MegaProvider.ps1')
. (Join-Path $PSScriptRoot '..\providers\S3Provider.ps1')
. (Join-Path $PSScriptRoot 'TeraBoxBridgeManager.ps1')
. (Join-Path $PSScriptRoot 'VirtualDriveManager.ps1')
. (Join-Path $PSScriptRoot 'CloudDeduplicationService.ps1')

$script:ActiveTransferJobs = @{}
$script:CloudTransferQueue = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
$script:TransferQueueStateUnavailable = $false
$script:CloudTransferVfsOwnershipCache = @{}
$script:CustomTransferQueueFile = $null

function Get-TransferQueueFilePath {
    if ($script:CustomTransferQueueFile) {
        return $script:CustomTransferQueueFile
    }
    $baseDir = if (Get-Command 'Get-NSCloudDriveDataRoot' -ErrorAction SilentlyContinue) {
        Get-NSCloudDriveDataRoot
    } elseif ($env:LOCALAPPDATA) {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive'
    } else {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        Join-Path $homeDir '.local/share/nsclouddrive'
    }
    $stateDir = Join-Path $baseDir 'state'
    if (-not (Test-Path -LiteralPath $stateDir)) {
        try { [void][System.IO.Directory]::CreateDirectory($stateDir) } catch { }
    }
    return (Join-Path $stateDir 'transfer-jobs.json')
}

$script:TransferQueueFile = (Get-TransferQueueFilePath)

# Staged revisions already confirmed on the provider, keyed by the same identity the
# pending summary uses. This is deliberately independent of queue jobs: clearing the
# completed list must not turn a preserved staged file back into a fresh upload.
$script:CloudTransferSettledStaged = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:CloudTransferSettledStagedLimit = 5000

function Get-CloudTransferFieldValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]$Item,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $false)]$DefaultValue = $null
    )

    return (Get-CloudProviderFieldValue $Item $Name $DefaultValue)
}

function Get-CloudTransferSettledStagedEntry {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Identity)

    if ([string]::IsNullOrEmpty($Identity)) { return $null }
    if ($script:CloudTransferSettledStaged.ContainsKey($Identity)) {
        return $script:CloudTransferSettledStaged[$Identity]
    }
    return $null
}

function Add-CloudTransferSettledStagedRevision {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Identity,
        [Parameter(Mandatory = $true)][int64]$Size,
        [Parameter(Mandatory = $true)][string]$LastWriteUtc
    )

    # A settlement without a revision timestamp cannot be matched safely, so it is
    # refused rather than stored as a wildcard.
    if ([string]::IsNullOrEmpty($Identity) -or [string]::IsNullOrWhiteSpace($LastWriteUtc)) { return }

    $script:CloudTransferSettledStaged[$Identity] = @{
        Size         = $Size
        LastWriteUtc = $LastWriteUtc
        ConfirmedUtc = [DateTime]::UtcNow.ToString('o')
    }

    if ($script:CloudTransferSettledStaged.Count -gt $script:CloudTransferSettledStagedLimit) {
        $excess = $script:CloudTransferSettledStaged.Count - $script:CloudTransferSettledStagedLimit
        $oldest = @($script:CloudTransferSettledStaged.GetEnumerator() |
            Sort-Object -Property @{ Expression = { [string]$_.Value.ConfirmedUtc } } |
            Select-Object -First $excess)
        foreach ($entry in $oldest) { [void]$script:CloudTransferSettledStaged.Remove($entry.Key) }
    }
}

function Update-CloudTransferSettledStagedLedger {
    [CmdletBinding()]
    param([object[]]$Jobs = @())

    foreach ($job in @($Jobs)) {
        if ($null -eq $job) { continue }
        if ([string](Get-CloudTransferFieldValue $job 'Status') -ne 'Completed and remotely confirmed') { continue }
        # Only adopted files need a durable settlement record; ordinary queue jobs keep
        # their own completed record and never leave a preserved staged source behind.
        if (-not [bool](Get-CloudTransferFieldValue $job 'RecoveredFromVfsCache')) { continue }

        $path = [string](Get-CloudTransferFieldValue $job 'DestinationFilePath')
        if ([string]::IsNullOrEmpty($path)) { $path = [string](Get-CloudTransferFieldValue $job 'RelativePath') }
        $accountId = [string](Get-CloudTransferFieldValue $job 'AccountId')
        $providerId = [string](Get-CloudTransferFieldValue $job 'ProviderId')
        $stagedWrite = [string](Get-CloudTransferFieldValue $job 'StagedSourceLastWriteUtc')
        if ([string]::IsNullOrEmpty($path) -or [string]::IsNullOrEmpty($accountId) -or [string]::IsNullOrWhiteSpace($stagedWrite)) { continue }

        $identity = Get-CloudTransferStagedIdentity -AccountId $accountId -ProviderId $providerId -RelativePath $path
        Add-CloudTransferSettledStagedRevision -Identity $identity `
            -Size ([int64](Get-CloudTransferFieldValue $job 'FileSizeBytes')) -LastWriteUtc $stagedWrite
    }
}

function Set-TransferQueueFilePath([string]$Path) {
    $script:CustomTransferQueueFile = $Path
}

# ==============================================================================
# COMMAND LINE & PATH SANITIZATION
# ==============================================================================

function Format-SafeProcessArgument([string]$Argument) {
    if ([string]::IsNullOrEmpty($Argument)) { return '""' }
    if ($Argument -notmatch '[\s"\\]') { return $Argument }
    $escaped = [regex]::Replace($Argument, '(\\+)(")', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    $escaped = $escaped -replace '"', '\"'
    return "`"$escaped`""
}

function Normalize-CloudPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $clean = $Path.Replace('\', '/').Trim()
    $clean = [regex]::Replace($clean, '[\x00-\x1F\x7F]', '')
    $segments = $clean.Split('/') | Where-Object { $_ -ne '' -and $_ -ne '.' }
    $resolved = [System.Collections.Generic.List[string]]::new()
    foreach ($seg in $segments) {
        if ($seg -eq '..') {
            if ($resolved.Count -gt 0) {
                $resolved.RemoveAt($resolved.Count - 1)
            }
        } else {
            $resolved.Add($seg)
        }
    }
    return ($resolved -join '/')
}

function Get-CloudTransferProviderId {
    [CmdletBinding()]
    param([AllowNull()][object]$Account)

    if ($null -eq $Account) { return '' }
    $provider = [string](Get-CloudTransferFieldValue $Account 'ProviderId')
    if ([string]::IsNullOrWhiteSpace($provider)) { return '' }
    return $provider.Trim().ToLowerInvariant()
}

function Get-CloudTransferPathIdentity {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Path = '',
        [bool]$IsLocal = $false
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    if ($IsLocal) {
        # Never call GetFullPath() on an rclone extended-length path: it rejects the
        # \\?\ prefix. Normalize the prefix first so identity stays stable.
        $localPath = $Path
        if ($localPath.StartsWith('\\?\UNC\', [System.StringComparison]::OrdinalIgnoreCase)) {
            $localPath = '\\' + $localPath.Substring(8)
        } elseif ($localPath.StartsWith('\\?\', [System.StringComparison]::Ordinal)) {
            $localPath = $localPath.Substring(4)
        }
        try {
            $normalizedLocalPath = [System.IO.Path]::GetFullPath($localPath).TrimEnd('\', '/')
            if ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { return $normalizedLocalPath }
            return $normalizedLocalPath.ToUpperInvariant()
        } catch {
            $fallbackLocalPath = $localPath.Replace('\', '/').TrimEnd('/')
            if ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { return $fallbackLocalPath }
            return $fallbackLocalPath.ToUpperInvariant()
        }
    }
    # Provider paths are case-sensitive even when the local client runs on
    # Windows. Preserve path case so distinct cloud objects never collapse.
    return (Normalize-CloudPath -Path $Path)
}

function Resolve-CloudTransferOperation {
    <#
    .SYNOPSIS
    Resolves the intended transfer operation from explicit account providers.

    Direction is never inferred from a drive letter, file name, extension, UI label
    or working directory. If either endpoint provider is unknown, the result is
    invalid and the caller must pause the job for reconciliation instead of guessing.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][object]$SourceAccount,
        [AllowEmptyString()][string]$SourcePath = '',
        [AllowNull()][object]$DestinationAccount,
        [AllowEmptyString()][string]$DestinationPath = '',
        [AllowEmptyString()][string]$DestinationFilePath = '',
        [AllowEmptyString()][string]$DeclaredOperationType = ''
    )

    $result = [ordered]@{
        IsValid             = $false
        OperationType       = 'Unknown'
        Direction           = 'Unknown'
        SourceProvider      = ''
        DestinationProvider = ''
        SourceAccountId     = ''
        DestinationAccountId = ''
        Reason              = ''
    }

    $result.SourceProvider = Get-CloudTransferProviderId $SourceAccount
    $result.DestinationProvider = Get-CloudTransferProviderId $DestinationAccount
    $result.SourceAccountId = [string](Get-CloudTransferFieldValue $SourceAccount 'Id')
    $result.DestinationAccountId = [string](Get-CloudTransferFieldValue $DestinationAccount 'Id')

    if ([string]::IsNullOrWhiteSpace($SourcePath)) {
        $result.Reason = 'Source path is missing; transfer direction cannot be established.'
        return $result
    }
    if ([string]::IsNullOrWhiteSpace($result.SourceProvider)) {
        $result.Reason = 'Source account provider is unknown; transfer direction cannot be established.'
        return $result
    }
    if ([string]::IsNullOrWhiteSpace($result.DestinationProvider)) {
        $result.Reason = 'Destination account provider is unknown; transfer direction cannot be established.'
        return $result
    }

    $srcLocal = ($result.SourceProvider -eq 'local')
    $dstLocal = ($result.DestinationProvider -eq 'local')

    if ($srcLocal -and $dstLocal) {
        $result.Reason = 'Source and destination are both local; there is no cloud operation to perform.'
        return $result
    }

    if ($srcLocal) {
        $result.OperationType = 'Upload'
        $result.Direction = 'Upload'
    } elseif ($dstLocal) {
        if ([string]::IsNullOrWhiteSpace($DestinationPath) -and [string]::IsNullOrWhiteSpace($DestinationFilePath)) {
            $result.Reason = 'Download destination path is missing; transfer direction cannot be established.'
            return $result
        }
        $result.OperationType = 'Download'
        $result.Direction = 'Download'
    } else {
        $result.OperationType = 'CloudCopy'
        $result.Direction = 'CloudToCloud'
    }

    if (-not [string]::IsNullOrWhiteSpace($DeclaredOperationType) -and $DeclaredOperationType -ne 'Unknown') {
        if ($DeclaredOperationType -ne $result.OperationType) {
            $result.Reason = "Persisted operation '$DeclaredOperationType' does not match its endpoints (resolved '$($result.OperationType)')."
            $result.OperationType = 'Unknown'
            $result.Direction = 'Unknown'
            return $result
        }
    }

    $result.IsValid = $true
    return $result
}

function Test-CloudTransferSameRemoteObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object]$SourceAccount,
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][object]$DestinationAccount,
        [Parameter(Mandatory = $true)][string]$DestinationFilePath
    )

    $sourceProvider = Get-CloudTransferProviderId $SourceAccount
    $destinationProvider = Get-CloudTransferProviderId $DestinationAccount
    if (-not $sourceProvider -or $sourceProvider -eq 'local' -or $sourceProvider -ne $destinationProvider) { return $false }

    $sourceAccountId = [string](Get-CloudTransferFieldValue $SourceAccount 'Id')
    $destinationAccountId = [string](Get-CloudTransferFieldValue $DestinationAccount 'Id')
    if (-not $sourceAccountId -or -not [string]::Equals($sourceAccountId, $destinationAccountId, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }

    $sourceIdentity = Normalize-CloudPath -Path $SourcePath
    $destinationIdentity = Normalize-CloudPath -Path $DestinationFilePath
    return [string]::Equals($sourceIdentity, $destinationIdentity, [System.StringComparison]::Ordinal)
}

function Get-RemoteCloudCopyCandidateStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object]$SourceInventoryMap,
        [Parameter(Mandatory = $true)][object]$DestinationInventoryMap,
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestinationFilePath,
        [Parameter(Mandatory = $true)][int64]$ExpectedSizeBytes,
        [AllowEmptyString()][string]$ExpectedSourceLastWriteUtc = ''
    )

    $sourceRelativePath = Normalize-CloudPath -Path $SourcePath
    $destinationRelativePath = Normalize-CloudPath -Path $DestinationFilePath
    $sourceParent = if ($sourceRelativePath.Contains('/')) { $sourceRelativePath.Substring(0, $sourceRelativePath.LastIndexOf('/')) } else { '' }
    $destinationParent = if ($destinationRelativePath.Contains('/')) { $destinationRelativePath.Substring(0, $destinationRelativePath.LastIndexOf('/')) } else { '' }
    $sourceScopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", $sourceParent
    $destinationScopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", $destinationParent

    if (-not $SourceInventoryMap.ContainsKey($sourceScopeKey) -or [string]$SourceInventoryMap[$sourceScopeKey]['Source'] -eq 'LiveProviderInventoryUnavailableScope') {
        return [ordered]@{ Status = 'Unavailable'; Reason = 'Source provider inventory is not currently available.' }
    }
    if (-not $SourceInventoryMap.ContainsKey($sourceRelativePath)) {
        return [ordered]@{ Status = 'SourceMissing'; Reason = 'The cloud source file is no longer present at its queued path.' }
    }
    $sourceItem = $SourceInventoryMap[$sourceRelativePath]
    if ([bool]$sourceItem['IsDirectory']) {
        return [ordered]@{ Status = 'SourceChanged'; Reason = 'The queued cloud source is now a directory.' }
    }
    if ([int64]$sourceItem['SizeBytes'] -ne $ExpectedSizeBytes) {
        return [ordered]@{ Status = 'SourceChanged'; Reason = 'The cloud source file size changed after it was queued.' }
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedSourceLastWriteUtc)) {
        $liveSourceLastWriteUtc = [string]$sourceItem['ModTime']
        if ([string]::IsNullOrWhiteSpace($liveSourceLastWriteUtc)) {
            return [ordered]@{ Status = 'Unavailable'; Reason = 'Live source revision metadata is unavailable; the queued cloud file was not copied.' }
        }
        $expectedSourceTime = [DateTimeOffset]::MinValue
        $liveSourceTime = [DateTimeOffset]::MinValue
        $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
        if (-not [DateTimeOffset]::TryParse($ExpectedSourceLastWriteUtc, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$expectedSourceTime) -or
            -not [DateTimeOffset]::TryParse($liveSourceLastWriteUtc, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$liveSourceTime)) {
            return [ordered]@{ Status = 'Unavailable'; Reason = 'Live source revision metadata could not be validated; the queued cloud file was not copied.' }
        }
        if ($expectedSourceTime.UtcTicks -ne $liveSourceTime.UtcTicks) {
            return [ordered]@{ Status = 'SourceChanged'; Reason = 'The cloud source file changed after it was queued.' }
        }
    }

    if (-not $DestinationInventoryMap.ContainsKey($destinationScopeKey) -or [string]$DestinationInventoryMap[$destinationScopeKey]['Source'] -eq 'LiveProviderInventoryUnavailableScope') {
        return [ordered]@{ Status = 'Unavailable'; Reason = 'Destination provider inventory is not currently available.' }
    }
    if ($DestinationInventoryMap.ContainsKey($destinationRelativePath)) {
        $destinationItem = $DestinationInventoryMap[$destinationRelativePath]
        if (-not [bool]$destinationItem['IsDirectory'] -and [int64]$destinationItem['SizeBytes'] -eq $ExpectedSizeBytes) {
            return [ordered]@{ Status = 'AlreadyInCloud'; Reason = 'The destination already contains the same name and exact byte size at this path.' }
        }
    }

    return [ordered]@{ Status = 'New'; Reason = 'The destination does not contain an exact name, path, and size match.' }
}

function Get-CloudTransferJobOperation {
    <#
    .SYNOPSIS
    Resolves a persisted job's operation without path or drive-letter inference.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Job)

    $declared = [string](Get-CloudTransferFieldValue $Job 'OperationType')
    $sourceProvider = [string](Get-CloudTransferFieldValue $Job 'SourceProvider')
    $destinationProvider = [string](Get-CloudTransferFieldValue $Job 'DestinationProvider')
    if ([string]::IsNullOrWhiteSpace($sourceProvider)) {
        $sourceProvider = Get-CloudTransferProviderId (Get-CloudTransferFieldValue $Job 'SourceAccount')
    }
    if ([string]::IsNullOrWhiteSpace($destinationProvider)) {
        $destinationProvider = Get-CloudTransferProviderId (Get-CloudTransferFieldValue $Job 'DestinationAccount')
    }

    $sourceAccountId = [string](Get-CloudTransferFieldValue $Job 'SourceAccountId')
    if ([string]::IsNullOrWhiteSpace($sourceAccountId)) {
        $sourceAccountId = [string](Get-CloudTransferFieldValue (Get-CloudTransferFieldValue $Job 'SourceAccount') 'Id')
    }
    $destinationAccountId = [string](Get-CloudTransferFieldValue $Job 'DestinationAccountId')
    if ([string]::IsNullOrWhiteSpace($destinationAccountId)) {
        $destinationAccountId = [string](Get-CloudTransferFieldValue (Get-CloudTransferFieldValue $Job 'DestinationAccount') 'Id')
    }

    $sourcePath = [string](Get-CloudTransferFieldValue $Job 'SourcePath')
    $destinationDirectory = [string](Get-CloudTransferFieldValue $Job 'DestinationDirectory')
    if ([string]::IsNullOrWhiteSpace($destinationDirectory)) {
        $destinationDirectory = [string](Get-CloudTransferFieldValue $Job 'DestinationPath')
    }
    $destinationFilePath = [string](Get-CloudTransferFieldValue $Job 'DestinationFilePath')
    if ([string]::IsNullOrWhiteSpace($destinationFilePath)) {
        $fileName = [string](Get-CloudTransferFieldValue $Job 'FileName')
        if ($fileName) {
            $destinationFilePath = if ($destinationDirectory) { Normalize-CloudPath "$destinationDirectory/$fileName" } else { $fileName }
        }
    }

    $sourceStub = @{ Id = $sourceAccountId; ProviderId = $sourceProvider }
    $destinationStub = @{ Id = $destinationAccountId; ProviderId = $destinationProvider }

    return Resolve-CloudTransferOperation `
        -SourceAccount $sourceStub `
        -SourcePath $sourcePath `
        -DestinationAccount $destinationStub `
        -DestinationPath $destinationDirectory `
        -DestinationFilePath $destinationFilePath `
        -DeclaredOperationType $declared
}

function Get-CloudTransferLogicalKey {
    [CmdletBinding()]
    param(
        [ValidateSet('Upload', 'Download', 'CloudCopy', 'Unknown')][string]$OperationType = 'Unknown',
        [string]$SourceProvider = '',
        [string]$SourceAccountId = '',
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [string]$DestinationProvider = '',
        [string]$DestinationAccountId = '',
        [Parameter(Mandatory = $true)][string]$DestinationFilePath,
        [int64]$FileSizeBytes = 0L,
        [string]$SourceLastWriteUtc = ''
    )

    $sourceIsLocal = ($SourceProvider -eq 'local')
    $destinationIsLocal = ($DestinationProvider -eq 'local')
    $sourceIdentity = Get-CloudTransferPathIdentity -Path $SourcePath -IsLocal $sourceIsLocal
    $destinationIdentity = Get-CloudTransferPathIdentity -Path $DestinationFilePath -IsLocal $destinationIsLocal
    $seed = @(
        $OperationType.ToLowerInvariant(),
        $SourceProvider.ToLowerInvariant(),
        $SourceAccountId.ToLowerInvariant(),
        $sourceIdentity,
        $DestinationProvider.ToLowerInvariant(),
        $DestinationAccountId.ToLowerInvariant(),
        $destinationIdentity,
        [string]$FileSizeBytes,
        $SourceLastWriteUtc
    ) -join "`n"
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($seed)
        $hash = [System.BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant()
        return $hash
    } finally { $sha.Dispose() }
}

# ==============================================================================
# SPEED & ETA CALCULATION ENGINE
# ==============================================================================

function Calculate-SmoothedSpeedAndEta {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int64]$BytesTransferred,

        [Parameter(Mandatory = $true)]
        [int64]$TotalBytes,

        [Parameter(Mandatory = $true)]
        [double]$InstantSpeedBytesPerSec,

        [double]$PreviousSmoothedSpeed = 0,

        [double]$SmoothingFactor = 0.25,

        [double]$ElapsedSeconds = 0
    )

    # 1. Exponential Moving Average for transfer speed to eliminate wild fluctuations
    $smoothedSpeed = if ($PreviousSmoothedSpeed -gt 0) {
        ($SmoothingFactor * $InstantSpeedBytesPerSec) + ((1.0 - $SmoothingFactor) * $PreviousSmoothedSpeed)
    } else {
        $InstantSpeedBytesPerSec
    }

    # 2. Average speed over the entire elapsed duration
    $averageSpeed = if ($ElapsedSeconds -gt 0.5) {
        $BytesTransferred / $ElapsedSeconds
    } else {
        $smoothedSpeed
    }

    # 3. ETA Calculation with division-by-zero protection and unknown-size handling
    $etaSeconds = $null
    $percentage = -1.0

    if ($TotalBytes -gt 0) {
        $pct = [Math]::Round(($BytesTransferred / $TotalBytes) * 100, 1)
        $percentage = [Math]::Min(100.0, [Math]::Max(0.0, $pct))

        $remainingBytes = [Math]::Max(0L, ($TotalBytes - $BytesTransferred))
        if ($remainingBytes -eq 0L) {
            $etaSeconds = 0
        } elseif ($smoothedSpeed -ge 256.0) {
            $eta = [Math]::Round($remainingBytes / $smoothedSpeed)
            # Bound ETA to reasonable range (max 30 days) to prevent integer overflow or absurd display
            $etaSeconds = [Math]::Min(2592000, [int]$eta)
        }
    }

    return [ordered]@{
        BytesTransferred = $BytesTransferred
        TotalBytes = $TotalBytes
        Percentage = $percentage
        InstantSpeedBytesPerSec = [Math]::Round($InstantSpeedBytesPerSec, 1)
        SmoothedSpeedBytesPerSec = [Math]::Round($smoothedSpeed, 1)
        AverageSpeedBytesPerSec = [Math]::Round($averageSpeed, 1)
        EtaSeconds = $etaSeconds
        ElapsedSeconds = [Math]::Round($ElapsedSeconds, 1)
    }
}

function Format-TransferSpeed([double]$BytesPerSec) {
    if ($BytesPerSec -ge 1GB) {
        return "$([Math]::Round($BytesPerSec / 1GB, 2)) GB/s"
    } elseif ($BytesPerSec -ge 1MB) {
        return "$([Math]::Round($BytesPerSec / 1MB, 2)) MB/s"
    } elseif ($BytesPerSec -ge 1KB) {
        return "$([Math]::Round($BytesPerSec / 1KB, 1)) KB/s"
    } elseif ($BytesPerSec -gt 0) {
        return "$([Math]::Round($BytesPerSec, 0)) B/s"
    } else {
        return "0 B/s"
    }
}

function Format-TransferThroughput([double]$BytesPerSec, [bool]$IsLoopbackStaging = $false) {
    if ($BytesPerSec -le 0) {
        return "0 B/s (0.0 Mbps)"
    }
    $mbps = [Math]::Round(($BytesPerSec * 8) / 1000000.0, 1)
    $mbpsStr = "{0:0.0}" -f $mbps
    $speedStr = if ($BytesPerSec -ge 1GB) {
        "$("{0:0.0}" -f ($BytesPerSec / 1GB)) GB/s"
    } elseif ($BytesPerSec -ge 1MB) {
        "$("{0:0.0}" -f ($BytesPerSec / 1MB)) MB/s"
    } elseif ($BytesPerSec -ge 1KB) {
        "$("{0:0.0}" -f ($BytesPerSec / 1KB)) KB/s"
    } else {
        "$([Math]::Round($BytesPerSec, 0)) B/s"
    }

    if ($IsLoopbackStaging) {
        return "Staging to local bridge: $speedStr ($mbpsStr Mbps) $([char]0x2022) Cloud upload pending"
    }
    return "$speedStr ($mbpsStr Mbps)"
}

function Test-ProviderUploadPreflight {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$Account,

        [Parameter(Mandatory = $true)]
        [int64]$FileSizeBytes,

        [string]$FileName = ''
    )

    $providerId = Get-CloudTransferProviderId $Account
    if ([string]::IsNullOrWhiteSpace($providerId)) { $providerId = 'gdrive' }
    $accountId = [string](Get-CloudTransferFieldValue $Account 'Id')
    $cleanFileName = if ($FileName) { $FileName } else { 'Selected file' }

    if ($providerId -eq 'terabox') {
        # Check TeraBox plan limits via CPX status endpoint
        $bridgeStatus = $null
        try {
            $bridgeStatus = Get-TeraBoxBridgeStatus -AccountId $accountId
        } catch { }

        $plan = if ($bridgeStatus -and $bridgeStatus.Plan) { $bridgeStatus.Plan } else { 'Free' }
        $isPremium = if ($bridgeStatus) { [bool]$bridgeStatus.IsPremium } else { $false }
        $maxFileLimit = if ($bridgeStatus -and $bridgeStatus.MaxFileSizeBytes -gt 0) {
            [int64]$bridgeStatus.MaxFileSizeBytes
        } elseif ($isPremium) {
            128L * 1000 * 1000 * 1000 # 128 GB
        } else {
            4L * 1000 * 1000 * 1000   # 4 GB
        }

        if ($FileSizeBytes -gt $maxFileLimit) {
            $fileGb = [Math]::Round($FileSizeBytes / 1GB, 2)
            $limitGb = if ($maxFileLimit -eq 4000000000L) { '4.0 GB' } elseif ($maxFileLimit -eq 128000000000L) { '128 GB' } else { "$([Math]::Round($maxFileLimit / 1GB, 1)) GB" }
            return [ordered]@{
                Allowed = $false
                Reason = "File '$cleanFileName' ($fileGb GB) exceeds your TeraBox $plan plan limit of $limitGb per file. Upload cancelled to prevent data loss."
                ErrorCode = 'PlanFileLimit'
                LimitBytes = $maxFileLimit
                ProviderId = $providerId
                Plan = $plan
            }
        }

        # Check quota if known
        if ($bridgeStatus -and $bridgeStatus.QuotaTotal -gt 0L) {
            $freeQuota = [Math]::Max(0L, ($bridgeStatus.QuotaTotal - $bridgeStatus.QuotaUsed))
            if ($FileSizeBytes -gt $freeQuota) {
                $reqGb = [Math]::Round($FileSizeBytes / 1GB, 2)
                $availGb = [Math]::Round($freeQuota / 1GB, 2)
                return [ordered]@{
                    Allowed = $false
                    Reason = "Insufficient TeraBox cloud storage quota. Required: $reqGb GB, Available: $availGb GB."
                    ErrorCode = 'QuotaExceeded'
                    LimitBytes = $freeQuota
                    ProviderId = $providerId
                    Plan = $plan
                }
            }
        }

        return [ordered]@{
            Allowed = $true
            Reason = ''
            ErrorCode = ''
            LimitBytes = $maxFileLimit
            ProviderId = $providerId
            Plan = $plan
        }
    } elseif ($providerId -eq 'gdrive') {
        # Google Drive single file max size is 5 TB
        $gdriveMaxFileLimit = 5497558138880L # 5 TB
        if ($FileSizeBytes -gt $gdriveMaxFileLimit) {
            return [ordered]@{
                Allowed = $false
                Reason = "File '$cleanFileName' exceeds Google Drive's 5 TB single file limit."
                ErrorCode = 'PlanFileLimit'
                LimitBytes = $gdriveMaxFileLimit
                ProviderId = $providerId
                Plan = 'Standard'
            }
        }

        return [ordered]@{
            Allowed = $true
            Reason = ''
            ErrorCode = ''
            LimitBytes = $gdriveMaxFileLimit
            ProviderId = $providerId
            Plan = 'Standard'
        }
    } else {
        return [ordered]@{
            Allowed = $true
            Reason = ''
            ErrorCode = ''
            LimitBytes = 0L
            ProviderId = $providerId
            Plan = 'Standard'
        }
    }
}

function Format-EtaTimeSpan([Nullable[int]]$Seconds) {
    if ($null -eq $Seconds) {
        return "Calculating..."
    }
    if ($Seconds -le 0) {
        return "0s"
    }
    $ts = [TimeSpan]::FromSeconds($Seconds)
    if ($ts.TotalHours -ge 1) {
        return "$([int]$ts.TotalHours)h $($ts.Minutes)m"
    } elseif ($ts.Minutes -ge 1) {
        return "$($ts.Minutes)m $($ts.Seconds)s"
    } else {
        return "$($ts.Seconds)s"
    }
}

# ==============================================================================
# PROVIDER TRANSFER ENVIRONMENT GENERATION
# ==============================================================================

function Get-CloudAccountTransferRemoteEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$Account,

        [Parameter(Mandatory = $true)]
        [string]$RemoteAlias
    )

    $rclonePath = Find-RcloneBinary
    if (-not $rclonePath -or -not (Test-Path -LiteralPath $rclonePath -PathType Leaf)) {
        throw "rclone binary not found. Cannot configure cloud transfer remote."
    }

    $providerId = Get-CloudTransferProviderId $Account
    if ([string]::IsNullOrWhiteSpace($providerId)) { $providerId = 'gdrive' }
    $accountId = [string](Get-CloudTransferFieldValue $Account 'Id')

    if ($providerId -eq 'local') {
        return @{}
    } elseif ($providerId -eq 'terabox') {
        # Dictionary-style access: the bridge status is an ordered dictionary
        # and carries no 'Error' key on the success path, so StrictMode
        # property access of a missing key would throw and mask the real
        # bridge failure instead of reporting it.
        $bridgeStatus = Start-TeraBoxBridge -AccountId $accountId
        if (-not ($bridgeStatus -is [System.Collections.IDictionary] -and $bridgeStatus['Success'])) {
            throw "Failed to start TeraBox loopback WebDAV bridge for transfer: $(if ($bridgeStatus -is [System.Collections.IDictionary]) { [string]$bridgeStatus['Error'] } else { 'unexpected bridge status' })"
        }
        $tbEnv = Get-TeraBoxBridgeRcloneEnvironment -BridgePassword $bridgeStatus['Password'] -Port $bridgeStatus['Port'] -RcloneBinary $rclonePath -RemoteName $RemoteAlias
        return $tbEnv
    } else {
        return (Get-CloudProviderRcloneEnvironment -ProviderId $providerId -AccountId $accountId -RemoteName $RemoteAlias -RcloneBinary $rclonePath)
    }
}

# ==============================================================================
# CLOUD FILE AND DIRECTORY LISTING
# ==============================================================================

function ConvertFrom-CloudDirectoryListingJson {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Json,

        [Parameter(Mandatory = $false)]
        [string]$Path = ''
    )

    if ([string]::IsNullOrWhiteSpace($Json)) {
        throw "Cloud directory listing returned no JSON for '$Path'."
    }
    $trimmedJson = $Json.Trim()
    if (-not $trimmedJson.StartsWith('[')) {
        throw "Cloud directory listing did not return an item array for '$Path'."
    }
    if ($trimmedJson -match '^\[\s*\]$') {
        $parsedItems = @()
    } else {
        try {
            $parsed = ConvertFrom-Json -InputObject $Json -ErrorAction Stop
        } catch {
            throw "Cloud directory listing returned invalid JSON for '$Path'."
        }
        if ($null -eq $parsed) {
            throw "Cloud directory listing contained an invalid empty item for '$Path'."
        }
        # Windows PowerShell 5.1 enumerates JSON arrays from ConvertFrom-Json;
        # wrapping the result restores the zero/one/many item shape on both 5.1
        # and PowerShell 7 without relying on the newer -NoEnumerate parameter.
        $parsedItems = @($parsed)
    }
    foreach ($entry in $parsedItems) {
        if ($null -eq $entry -or -not $entry.PSObject.Properties['Name'] -or -not $entry.PSObject.Properties['IsDir']) {
            throw "Cloud directory listing contained an invalid item for '$Path'."
        }
        if ([string]::IsNullOrWhiteSpace([string]$entry.Name)) {
            throw "Cloud directory listing contained an item without a name for '$Path'."
        }
        if (-not [bool]$entry.IsDir) {
            $entrySize = 0L
            if (-not $entry.PSObject.Properties['Size'] -or -not [int64]::TryParse([string]$entry.Size, [ref]$entrySize) -or $entrySize -lt 0L) {
                throw "Cloud directory listing contained a file without a valid size for '$Path'."
            }
        }
    }
    return ,$parsedItems
}

function Get-CloudDirectoryContents {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$Account,

        [string]$Path = '',

        [switch]$BypassLocalMount = $false
    )

    $providerId = Get-CloudTransferProviderId $Account
    if ([string]::IsNullOrWhiteSpace($providerId)) { $providerId = 'gdrive' }
    $accountId = [string](Get-CloudTransferFieldValue $Account 'Id')

    if ($providerId -eq 'local') {
        $localDir = $Path
        $items = @()
        if (Test-Path -LiteralPath $localDir -PathType Container) {
            $children = Get-ChildItem -LiteralPath $localDir -ErrorAction SilentlyContinue
            foreach ($child in $children) {
                $isDir = $child.PSIsContainer
                $relPath = if ($Path) { "$Path/$($child.Name)" } else { $child.Name }
                $items += [ordered]@{
                    Name = $child.Name
                    Path = $relPath
                    IsDir = [bool]$isDir
                    Size = if ($isDir) { 0L } else { [int64]$child.Length }
                    MimeType = ''
                    ModTime = $child.LastWriteTime.ToString('o')
                    Hash = ''
                }
            }
        }
        return $items
    }

    # Fast-path: If the drive is already mounted locally in Windows Explorer and bypass was not requested
    if (-not $BypassLocalMount) {
        try {
            $mountStatus = Get-VirtualDriveStatus -AccountId $accountId -ProviderId $providerId
            if ($mountStatus -and $mountStatus.IsMounted -and (Test-Path -LiteralPath $mountStatus.DriveRoot)) {
                $cleanPath = Normalize-CloudPath -Path $Path
                $localDir = if ($cleanPath) { Join-Path $mountStatus.DriveRoot ($cleanPath.Replace('/', '\')) } else { $mountStatus.DriveRoot }
                if (Test-Path -LiteralPath $localDir) {
                    $items = @()
                    $children = Get-ChildItem -LiteralPath $localDir -ErrorAction SilentlyContinue
                    foreach ($child in $children) {
                        $isDir = $child.PSIsContainer
                        $relPath = if ($cleanPath) { "$cleanPath/$($child.Name)" } else { $child.Name }
                        $items += [ordered]@{
                            Name = $child.Name
                            Path = $relPath
                            IsDir = [bool]$isDir
                            Size = if ($isDir) { 0L } else { [int64]$child.Length }
                            MimeType = ''
                            ModTime = $child.LastWriteTime.ToString('o')
                            Hash = ''
                        }
                    }
                    return $items
                }
            }
        } catch { }
    }

    $rclonePath = Find-RcloneBinary
    if (-not $rclonePath -or -not (Test-Path -LiteralPath $rclonePath -PathType Leaf)) {
        throw "rclone binary not found."
    }

    $tempRemote = "browse_" + [Guid]::NewGuid().ToString('N').Substring(0, 6)
    $envVars = Get-CloudAccountTransferRemoteEnvironment -Account $Account -RemoteAlias $tempRemote

    $cleanPath = Normalize-CloudPath -Path $Path
    $targetSpec = if ($cleanPath) { "${tempRemote}:${cleanPath}" } else { "${tempRemote}:" }
    $safeTargetArg = Format-SafeProcessArgument $targetSpec

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $rclonePath
    $psi.Arguments = "lsjson $safeTargetArg --max-depth 1 --hash"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    foreach ($k in $envVars.Keys) {
        $psi.EnvironmentVariables[$k] = $envVars[$k]
    }

    $listingCancellationSource = $null
    $listingCancellationVariable = Get-Variable -Name 'CloudDirectoryListingCancellationSource' -Scope Global -ErrorAction SilentlyContinue
    if ($listingCancellationVariable) { $listingCancellationSource = $listingCancellationVariable.Value }

    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()

        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $proc.WaitForExit(100)) {
            if ($listingCancellationSource -and $listingCancellationSource.IsCancellationRequested) {
                throw 'Cloud directory listing was cancelled.'
            }
            if ($sw.ElapsedMilliseconds -gt 15000) {
                throw "Timed out waiting for directory listing of '$cleanPath'."
            }
            try {
                if ([System.Windows.Application]::Current) {
                    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Background)
                }
            } catch { }
        }
        $proc.WaitForExit()
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result

        if ($proc.ExitCode -ne 0) {
            $sanitizedErr = Format-SanitizedDiagnosticMessage $stderr
            throw "Failed to list cloud directory '$cleanPath': $sanitizedErr"
        }
    } finally {
        if ($proc -and -not $proc.HasExited) {
            try { $proc.Kill() } catch { }
            try { $proc.WaitForExit(2000) | Out-Null } catch { }
        }
        if ($proc) { try { $proc.Dispose() } catch { } }
    }

    $parsed = ConvertFrom-CloudDirectoryListingJson -Json $stdout -Path $cleanPath

    $items = @()
    foreach ($item in $parsed) {
        if ($null -eq $item -or -not $item.PSObject.Properties['Name']) {
            throw "Cloud directory listing contained an invalid item for '$cleanPath'."
        }
        $itemHash = ''
        if ($item.PSObject.Properties['Hashes'] -and $null -ne $item.Hashes) {
            if ($item.Hashes.PSObject.Properties['MD5'] -and -not [string]::IsNullOrEmpty([string]$item.Hashes.MD5)) {
                $itemHash = [string]$item.Hashes.MD5
            } elseif ($item.Hashes.PSObject.Properties['md5'] -and -not [string]::IsNullOrEmpty([string]$item.Hashes.md5)) {
                $itemHash = [string]$item.Hashes.md5
            }
        }

        $itemName = [string]$item.Name
        $itemPath = if ($item.PSObject.Properties['Path']) { [string]$item.Path } else { '' }
        $itemIsDir = [bool]$item.IsDir
        $itemSize = if ($item.PSObject.Properties['Size'] -and $item.Size -ge 0) { [int64]$item.Size } else { 0L }
        $itemMime = if ($item.PSObject.Properties['MimeType']) { [string]$item.MimeType } else { '' }
        $itemMod = if ($item.PSObject.Properties['ModTime']) { [string]$item.ModTime } else { '' }

        $items += [ordered]@{
            Name = $itemName
            Path = $itemPath
            IsDir = $itemIsDir
            Size = $itemSize
            MimeType = $itemMime
            ModTime = $itemMod
            Hash = $itemHash
        }
    }

    return $items
}

# ==============================================================================
# REMOTE CLOUD FILE VERIFICATION
# ==============================================================================

function Test-RemoteCloudFileVerification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$Account,

        [Parameter(Mandatory = $true)]
        [string]$RemotePath,

        [int64]$ExpectedSizeBytes = -1L,

        [string]$LocalSourcePath = '',

        [string]$ExpectedMd5Hash = ''
    )

    $providerId = Get-CloudTransferProviderId $Account
    if ([string]::IsNullOrWhiteSpace($providerId)) { $providerId = 'gdrive' }
    $effectiveExpectedMd5 = ''
    if (-not [string]::IsNullOrWhiteSpace($ExpectedMd5Hash)) {
        $effectiveExpectedMd5 = $ExpectedMd5Hash.Trim().ToLowerInvariant()
    }

    if ($providerId -eq 'local' -or (Test-Path -LiteralPath $RemotePath -PathType Leaf)) {
        if (Test-Path -LiteralPath $RemotePath -PathType Leaf) {
            $fi = [System.IO.FileInfo]::new($RemotePath)
            if ($ExpectedSizeBytes -ge 0L -and $fi.Length -ne $ExpectedSizeBytes) {
                return [ordered]@{
                    Verified = $false
                    Status = 'Failed'
                    Reason = "Local file size mismatch for '$($fi.Name)': local has $($fi.Length) bytes, expected $ExpectedSizeBytes bytes."
                    RemoteSizeBytes = $fi.Length
                    ExpectedSizeBytes = $ExpectedSizeBytes
                    RemoteHash = ''
                    ExpectedHash = $effectiveExpectedMd5
                    VerificationType = 'Size'
                    ProviderId = $providerId
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($effectiveExpectedMd5)) {
                $localHash = ''
                $md5 = [System.Security.Cryptography.MD5]::Create()
                $fs = $null
                try {
                    $fs = [System.IO.File]::OpenRead($RemotePath)
                    $hashBytes = $md5.ComputeHash($fs)
                    $localHash = [System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()
                } finally {
                    if ($null -ne $fs) { $fs.Dispose() }
                    $md5.Dispose()
                }

                if ($localHash -ne $effectiveExpectedMd5) {
                    return [ordered]@{
                        Verified = $false
                        Status = 'Failed'
                        Reason = "Local file MD5 checksum mismatch for '$($fi.Name)': destination has '$localHash', expected '$effectiveExpectedMd5'."
                        RemoteSizeBytes = $fi.Length
                        ExpectedSizeBytes = $ExpectedSizeBytes
                        RemoteHash = $localHash
                        ExpectedHash = $effectiveExpectedMd5
                        VerificationType = 'MD5Checksum'
                        ProviderId = $providerId
                    }
                }

                return [ordered]@{
                    Verified = $true
                    Status = 'Remotely confirmed'
                    Reason = ''
                    RemoteSizeBytes = $fi.Length
                    ExpectedSizeBytes = $ExpectedSizeBytes
                    RemoteHash = $localHash
                    ExpectedHash = $effectiveExpectedMd5
                    VerificationType = 'MD5Checksum'
                    ProviderId = $providerId
                }
            }

            return [ordered]@{
                Verified = $true
                Status = 'Remotely confirmed'
                Reason = ''
                RemoteSizeBytes = $fi.Length
                ExpectedSizeBytes = $ExpectedSizeBytes
                RemoteHash = ''
                ExpectedHash = ''
                VerificationType = 'SizeAndPresence'
                ProviderId = $providerId
            }
        } else {
            return [ordered]@{
                Verified = $false
                Status = 'Failed'
                Reason = "File not found at destination path: $RemotePath"
                RemoteSizeBytes = 0L
                ExpectedSizeBytes = $ExpectedSizeBytes
                RemoteHash = ''
                ExpectedHash = $effectiveExpectedMd5
                VerificationType = 'None'
                ProviderId = $providerId
            }
        }
    }

    $cleanPath = Normalize-CloudPath -Path $RemotePath
    $parentPath = ''
    $fileName = $cleanPath
    if ($cleanPath.Contains('/')) {
        $idx = $cleanPath.LastIndexOf('/')
        $parentPath = $cleanPath.Substring(0, $idx)
        $fileName = $cleanPath.Substring($idx + 1)
    }

    try {
        $items = Get-CloudDirectoryContents -Account $Account -Path $parentPath -BypassLocalMount
        $found = $null
        foreach ($item in @($items)) {
            if ($item.Contains('Name') -and $item['Name'] -eq $fileName) {
                $found = $item
                break
            }
        }

        if (-not $found) {
            return [ordered]@{
                Verified = $false
                Status = 'Failed'
                Reason = "File '$fileName' not found on remote cloud provider after upload completed."
                RemoteSizeBytes = 0L
                ExpectedSizeBytes = $ExpectedSizeBytes
                RemoteHash = ''
                ExpectedHash = $effectiveExpectedMd5
                VerificationType = 'None'
                ProviderId = $providerId
            }
        }

        $remoteSize = if ($found.Contains('Size')) { [int64]$found['Size'] } else { 0L }
        $remoteHash = if ($found.Contains('Hash')) { [string]$found['Hash'] } else { '' }

        if ($ExpectedSizeBytes -ge 0L -and $remoteSize -ne $ExpectedSizeBytes) {
            return [ordered]@{
                Verified = $false
                Status = 'Failed'
                Reason = "Remote file size mismatch for '$fileName': remote has $remoteSize bytes, expected $ExpectedSizeBytes bytes."
                RemoteSizeBytes = $remoteSize
                ExpectedSizeBytes = $ExpectedSizeBytes
                RemoteHash = $remoteHash
                ExpectedHash = $effectiveExpectedMd5
                VerificationType = 'Size'
                ProviderId = $providerId
            }
        }

        $verificationType = 'SizeAndPresence'

        if ($providerId -in @('gdrive', 'google')) {
            # Compute expected MD5 if not provided and local source exists
            if ([string]::IsNullOrWhiteSpace($effectiveExpectedMd5) -and -not [string]::IsNullOrWhiteSpace($LocalSourcePath) -and (Test-Path -LiteralPath $LocalSourcePath -PathType Leaf)) {
                $md5 = [System.Security.Cryptography.MD5]::Create()
                $fs = $null
                try {
                    $fs = [System.IO.File]::OpenRead($LocalSourcePath)
                    $hashBytes = $md5.ComputeHash($fs)
                    $effectiveExpectedMd5 = [System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()
                } catch {
                    $effectiveExpectedMd5 = ''
                } finally {
                    if ($null -ne $fs) { $fs.Dispose() }
                    $md5.Dispose()
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($remoteHash) -and -not [string]::IsNullOrWhiteSpace($effectiveExpectedMd5)) {
                if ($remoteHash.ToLowerInvariant() -ne $effectiveExpectedMd5) {
                    return [ordered]@{
                        Verified = $false
                        Status = 'Failed'
                        Reason = "Remote MD5 checksum mismatch for '$fileName': remote has '$remoteHash', source has '$effectiveExpectedMd5'."
                        RemoteSizeBytes = $remoteSize
                        ExpectedSizeBytes = $ExpectedSizeBytes
                        RemoteHash = $remoteHash
                        ExpectedHash = $effectiveExpectedMd5
                        VerificationType = 'MD5Checksum'
                        ProviderId = $providerId
                    }
                }
                $verificationType = 'MD5Checksum'
            } else {
                $verificationType = 'SizeAndPresence'
            }
        } elseif ($providerId -eq 'terabox') {
            # TeraBox does not expose MD5 in WebDAV lsjson. Verify size matches $ExpectedSizeBytes and $found.ModTime is present.
            $modTime = if ($found.Contains('ModTime')) { [string]$found['ModTime'] } else { '' }
            if ([string]::IsNullOrWhiteSpace($modTime)) {
                return [ordered]@{
                    Verified = $false
                    Status = 'Failed'
                    Reason = "Remote file '$fileName' on TeraBox is missing modification timestamp metadata."
                    RemoteSizeBytes = $remoteSize
                    ExpectedSizeBytes = $ExpectedSizeBytes
                    RemoteHash = $remoteHash
                    ExpectedHash = $effectiveExpectedMd5
                    VerificationType = 'SizeAndModTime'
                    ProviderId = $providerId
                }
            }
            $verificationType = 'SizeAndModTime'
        } elseif ($providerId -in @('vps', 'proton', 'mega', 's3')) {
            # VPS, Proton, MEGA, and S3 verify file presence and exact size match
            $verificationType = 'SizeAndPresence'
        } else {
            $verificationType = 'SizeAndPresence'
        }

        try {
            $recAccId = [string](Get-CloudTransferFieldValue $Account 'Id')
            Record-CloudDedupVerifiedFile `
                -AccountId $recAccId `
                -ProviderId $providerId `
                -RemotePath $cleanPath `
                -SizeBytes $remoteSize `
                -RemoteHash $remoteHash
        } catch { }

        return [ordered]@{
            Verified = $true
            Status = 'Remotely confirmed'
            Reason = ''
            RemoteSizeBytes = $remoteSize
            ExpectedSizeBytes = $ExpectedSizeBytes
            RemoteHash = $remoteHash
            ExpectedHash = $effectiveExpectedMd5
            VerificationType = $verificationType
            ProviderId = $providerId
        }
    } catch {
        return [ordered]@{
            Verified = $false
            Status = 'Remote state unknown'
            Reason = "Could not verify remote file '$fileName': $($_.Exception.Message)"
            RemoteSizeBytes = 0L
            ExpectedSizeBytes = $ExpectedSizeBytes
            RemoteHash = ''
            ExpectedHash = $effectiveExpectedMd5
            VerificationType = 'None'
            ProviderId = $providerId
        }
    }
}

# ==============================================================================
# START CLOUD-TO-CLOUD TRANSFER
# ==============================================================================

function Start-CloudTransfer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$SourceAccount,

        [Parameter(Mandatory = $true)]
        [string]$SourcePath,

        [Parameter(Mandatory = $true)]
        [object]$DestinationAccount,

        [Parameter(Mandatory = $false)]
        [string]$DestinationPath = '',

        [ValidateSet('Overwrite', 'Skip', 'Rename')]
        [string]$ConflictAction = 'Skip',

        [switch]$IsMove,

        # Explicit persisted intent. When supplied, it is validated against the
        # account providers; it never overrides them.
        [ValidateSet('Upload', 'Download', 'CloudCopy', '')]
        [string]$OperationType = '',

        [int64]$FileSizeBytes = 0L,

        [string]$BandwidthLimit = ''
    )

    $rclonePath = Find-RcloneBinary
    if (-not $rclonePath -or -not (Test-Path -LiteralPath $rclonePath -PathType Leaf)) {
        throw "rclone binary not found. Cannot start transfer."
    }

    if ([string]::IsNullOrEmpty($BandwidthLimit)) {
        try {
            if (Get-Command Get-EffectiveBandwidthLimitRate -ErrorAction SilentlyContinue) {
                $BandwidthLimit = Get-EffectiveBandwidthLimitRate
            }
        } catch { }
    }

    $jobId = "transfer_" + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $srcRemote = "src_" + $jobId
    $dstRemote = "dst_" + $jobId

    $srcEnv = Get-CloudAccountTransferRemoteEnvironment -Account $SourceAccount -RemoteAlias $srcRemote
    $dstEnv = Get-CloudAccountTransferRemoteEnvironment -Account $DestinationAccount -RemoteAlias $dstRemote

    $cleanSrcPath = Normalize-CloudPath -Path $SourcePath
    $cleanDstPath = Normalize-CloudPath -Path $DestinationPath

    # Pre-flight check on destination account plan and file size limits.
    # A local destination has no provider upload plan to check.
    if ($DestinationAccount -and (Get-CloudTransferProviderId $DestinationAccount) -ne 'local') {
        $srcSize = 0L
        if ($OperationType -eq 'CloudCopy' -and $PSBoundParameters.ContainsKey('FileSizeBytes')) {
            # The durable CloudCopy batch already captured a validated source size
            # from its live parent listing and revalidates that revision immediately
            # before launch. Avoid one provider listing per file here.
            $srcSize = $FileSizeBytes
        } else {
            try {
                $srcItems = @(Get-CloudDirectoryContents -Account $SourceAccount -Path $cleanSrcPath)
                if ($srcItems.Count -eq 1 -and (-not $srcItems[0].IsDir)) {
                    $srcSize = [int64]$srcItems[0].Size
                }
            } catch { }
        }

        if ($srcSize -gt 0L) {
            $fName = if ($cleanSrcPath.Contains('/')) { $cleanSrcPath.Substring($cleanSrcPath.LastIndexOf('/') + 1) } else { $cleanSrcPath }
            $preflight = Test-ProviderUploadPreflight -Account $DestinationAccount -FileSizeBytes $srcSize -FileName $fName
            if (-not $preflight.Allowed) {
                throw $preflight.Reason
            }
        }
    }

    $operation = Resolve-CloudTransferOperation `
        -SourceAccount $SourceAccount `
        -SourcePath $SourcePath `
        -DestinationAccount $DestinationAccount `
        -DestinationPath $DestinationPath `
        -DestinationFilePath $DestinationPath `
        -DeclaredOperationType $OperationType
    if (-not $operation.IsValid) {
        throw "Transfer direction could not be resolved safely: $($operation.Reason)"
    }

    # Local endpoints come from the account provider only. A drive letter, file
    # extension or a path that happens to exist locally must never flip direction.
    $srcIsLocal = ($operation.SourceProvider -eq 'local')
    $dstIsLocal = ($operation.DestinationProvider -eq 'local')

    $srcSpec = if ($srcIsLocal) { $SourcePath } else { if ($cleanSrcPath) { "${srcRemote}:${cleanSrcPath}" } else { "${srcRemote}:" } }
    $dstSpec = if ($dstIsLocal) { $DestinationPath } else { if ($cleanDstPath) { "${dstRemote}:${cleanDstPath}" } else { "${dstRemote}:" } }

    # Isolate rclone progress and diagnostic stream to dedicated job log file.
    # CRITICAL CLR SAFETY: Direct process stdout/stderr pipe redirection via Add_ErrorDataReceived / Add_OutputDataReceived
    # executes delegates on CLR ThreadPool threads without a PowerShell runspace in TLS, causing instant process termination
    # via PSInvalidOperationException (0xe0434352). Writing to a dedicated log file eliminates threadpool delegates,
    # prevents pipe buffer deadlocks, and guarantees 100% thread-safe progress consumption.
    $baseDataDir = if (Get-Command 'Get-NSCloudDriveDataRoot' -ErrorAction SilentlyContinue) {
        Get-NSCloudDriveDataRoot
    } elseif ($env:LOCALAPPDATA) {
        Join-Path $env:LOCALAPPDATA 'NSCloudDrive'
    } else {
        $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
        Join-Path $homeDir '.local/share/nsclouddrive'
    }
    $transferLogDir = Join-Path (Join-Path $baseDataDir 'logs') 'transfers'
    if (-not (Test-Path -LiteralPath $transferLogDir)) {
        try { [void][System.IO.Directory]::CreateDirectory($transferLogDir) } catch { }
    }
    $jobLogPath = Join-Path $transferLogDir "transfer_${jobId}.log"

    # Build rclone streaming arguments
    # Important: Uses rclone copy/move streaming relay. No large file writes to local OS drive.
    $commandVerb = if ($IsMove) { 'move' } else { 'copy' }
    $rawArgs = @(
        $commandVerb,
        $srcSpec,
        $dstSpec,
        '--stats', '500ms',
        '--use-json-log',
        '-v',
        '--log-file', $jobLogPath,
        '--retries', '3',
        '--low-level-retries', '5'
    )

    if ($ConflictAction -eq 'Skip') {
        # A path-only ignore-existing rule silently preserves stale files. The
        # product's duplicate identity is exact relative path plus byte size,
        # so let rclone replace same-path files whose size differs.
        $rawArgs += '--size-only'
    }

    # Add chunked resumable upload arguments for Google Drive
    $dstProv = Get-CloudTransferProviderId $DestinationAccount
    if ($dstProv -match '(?i)(?:gdrive|google)') {
        $rawArgs += @(
            '--drive-chunk-size', '32M',
            '--drive-upload-cutoff', '32M',
            '--drive-pacer-min-sleep', '10ms',
            '--tpslimit', '10'
        )
    }

    if (-not [string]::IsNullOrEmpty($BandwidthLimit) -and $BandwidthLimit -ne 'off') {
        $rawArgs += '--bwlimit'
        $rawArgs += [regex]::Replace($BandwidthLimit, '[^0-9a-zA-Z]', '')
    }

    $escapedArgs = ($rawArgs | ForEach-Object { Format-SafeProcessArgument $_ }) -join ' '

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $rclonePath
    $psi.Arguments = $escapedArgs
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $false
    $psi.RedirectStandardError = $false
    $psi.CreateNoWindow = $true

    # Merge environment variables for both remotes
    foreach ($k in $srcEnv.Keys) { $psi.EnvironmentVariables[$k] = $srcEnv[$k] }
    foreach ($k in $dstEnv.Keys) { $psi.EnvironmentVariables[$k] = $dstEnv[$k] }

    $logBuffer = [System.Collections.Generic.List[string]]::new()
    $errorBuffer = [System.Collections.Generic.List[string]]::new()

    $isLoopbackStaging = ((Get-CloudTransferProviderId $DestinationAccount) -eq 'terabox')

    $jobRecord = [ordered]@{
        JobId = $jobId
        Process = $null
        StartTime = [DateTime]::UtcNow
        EndTime = $null
        SourceAccount = $SourceAccount
        DestinationAccount = $DestinationAccount
        SourcePath = $SourcePath
        DestinationPath = $DestinationPath
        IsMove = [bool]$IsMove
        ConflictAction = $ConflictAction
        Status = 'Uploading to provider'
        VerificationStatus = 'Uploading to provider'
        IsLoopbackStaging = [bool]$isLoopbackStaging
        IsPaused = $false
        BytesTransferred = 0L
        TotalBytes = 0L
        SmoothedSpeed = 0.0
        AverageSpeed = 0.0
        EtaSeconds = $null
        Percentage = 0.0
        LastError = ''
        RemoteHash = ''
        VerificationType = ''
        RecentLogs = $logBuffer
        RecentErrors = $errorBuffer
        Mode = 'Streaming Relay'
        IsServerSide = $false
        LogFilePath = $jobLogPath
        LogFileOffset = 0L
    }

    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    $proc.EnableRaisingEvents = $false

    $proc.Start() | Out-Null

    $jobRecord.Process = $proc
    $script:ActiveTransferJobs[$jobId] = $jobRecord

    return $jobRecord
}

function Update-CloudTransferJobProgressFromLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$JobRecord
    )

    $logPath = [string](Get-CloudTransferFieldValue $JobRecord 'LogFilePath')
    if ([string]::IsNullOrEmpty($logPath) -or -not (Test-Path -LiteralPath $logPath -PathType Leaf)) {
        return
    }

    $offset = [int64](Get-CloudTransferFieldValue $JobRecord 'LogFileOffset' 0L)
    $newLines = [System.Collections.Generic.List[string]]::new()

    try {
        $fs = [System.IO.FileStream]::new($logPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            if ($fs.Length -gt $offset) {
                $fs.Seek($offset, [System.IO.SeekOrigin]::Begin) | Out-Null
                $reader = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8)
                while (-not $reader.EndOfStream) {
                    $line = $reader.ReadLine()
                    if (-not [string]::IsNullOrWhiteSpace($line)) {
                        $newLines.Add($line)
                    }
                }
                if ($JobRecord -is [System.Collections.IDictionary]) {
                    $JobRecord['LogFileOffset'] = $fs.Position
                } elseif ($JobRecord.PSObject.Properties['LogFileOffset']) {
                    $JobRecord.LogFileOffset = $fs.Position
                }
            }
        } finally {
            $fs.Dispose()
        }
    } catch { }

    foreach ($line in $newLines) {
        try {
            $parsed = $line | ConvertFrom-Json
            if ($parsed -and $parsed.PSObject.Properties['stats'] -and $parsed.stats) {
                $st = $parsed.stats
                $bTrans = if ($st.PSObject.Properties['bytes']) { [int64]$st.bytes } else { 0L }
                $tBytes = if ($st.PSObject.Properties['totalBytes']) { [int64]$st.totalBytes } else { 0L }
                $spd = if ($st.PSObject.Properties['speed']) { [double]$st.speed } else { 0.0 }
                $elap = if ($st.PSObject.Properties['elapsedTime']) { [double]$st.elapsedTime } else { 0.0 }

                $prevSpeed = [double](Get-CloudTransferFieldValue $JobRecord 'SmoothedSpeed' 0.0)
                $calc = Calculate-SmoothedSpeedAndEta -BytesTransferred $bTrans -TotalBytes $tBytes -InstantSpeedBytesPerSec $spd -PreviousSmoothedSpeed $prevSpeed -ElapsedSeconds $elap

                if ($JobRecord -is [System.Collections.IDictionary]) {
                    $JobRecord['BytesTransferred'] = $calc.BytesTransferred
                    $JobRecord['TotalBytes'] = $calc.TotalBytes
                    $JobRecord['Percentage'] = $calc.Percentage
                    $JobRecord['SmoothedSpeed'] = $calc.SmoothedSpeedBytesPerSec
                    $JobRecord['AverageSpeed'] = $calc.AverageSpeedBytesPerSec
                    $JobRecord['EtaSeconds'] = $calc.EtaSeconds
                    if ($st.PSObject.Properties['errors'] -and [int]$st.errors -gt 0) {
                        $JobRecord['LastError'] = "Errors recorded during transfer: $($st.errors)"
                    }
                } else {
                    $JobRecord.BytesTransferred = $calc.BytesTransferred
                    $JobRecord.TotalBytes = $calc.TotalBytes
                    $JobRecord.Percentage = $calc.Percentage
                    $JobRecord.SmoothedSpeed = $calc.SmoothedSpeedBytesPerSec
                    $JobRecord.AverageSpeed = $calc.AverageSpeedBytesPerSec
                    $JobRecord.EtaSeconds = $calc.EtaSeconds
                    if ($st.PSObject.Properties['errors'] -and [int]$st.errors -gt 0) {
                        $JobRecord.LastError = "Errors recorded during transfer: $($st.errors)"
                    }
                }
            } elseif ($parsed -and $parsed.PSObject.Properties['msg'] -and $parsed.msg) {
                $sanitizedMsg = Format-SanitizedDiagnosticMessage $parsed.msg
                if ($parsed.PSObject.Properties['level'] -and $parsed.level -eq 'error') {
                    if ($JobRecord -is [System.Collections.IDictionary]) {
                        $JobRecord['LastError'] = $sanitizedMsg
                        if ($JobRecord.Contains('RecentErrors') -and $JobRecord['RecentErrors'] -is [System.Collections.IList]) {
                            $JobRecord['RecentErrors'].Add($sanitizedMsg) | Out-Null
                        }
                    } else {
                        $JobRecord.LastError = $sanitizedMsg
                        if ($JobRecord.RecentErrors -is [System.Collections.IList]) {
                            $JobRecord.RecentErrors.Add($sanitizedMsg) | Out-Null
                        }
                    }
                } else {
                    if ($JobRecord -is [System.Collections.IDictionary]) {
                        if ($JobRecord.Contains('RecentLogs') -and $JobRecord['RecentLogs'] -is [System.Collections.IList]) {
                            $JobRecord['RecentLogs'].Add($sanitizedMsg) | Out-Null
                        }
                    } else {
                        if ($JobRecord.RecentLogs -is [System.Collections.IList]) {
                            $JobRecord.RecentLogs.Add($sanitizedMsg) | Out-Null
                        }
                    }
                }
            }
        } catch {
            $clean = Format-SanitizedDiagnosticMessage $line
            if ($JobRecord -is [System.Collections.IDictionary]) {
                if ($JobRecord.Contains('RecentLogs') -and $JobRecord['RecentLogs'] -is [System.Collections.IList]) {
                    $JobRecord['RecentLogs'].Add($clean) | Out-Null
                }
            } else {
                if ($JobRecord.RecentLogs -is [System.Collections.IList]) {
                    $JobRecord.RecentLogs.Add($clean) | Out-Null
                }
            }
        }
    }
}

# ==============================================================================
# TRANSFER STATUS, SUSPEND, RESUME, AND CANCELLATION
# ==============================================================================

function Get-CloudTransferStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$JobId
    )

    if (-not $script:ActiveTransferJobs.ContainsKey($JobId)) {
        return $null
    }

    $job = $script:ActiveTransferJobs[$JobId]
    Update-CloudTransferJobProgressFromLog -JobRecord $job

    $proc = $job.Process

    if ($proc) {
        if ($proc.HasExited) {
            Update-CloudTransferJobProgressFromLog -JobRecord $job
            $job.EndTime = [DateTime]::UtcNow
            if ($proc.ExitCode -eq 0) {
                if ($job.VerificationStatus -ne 'Remotely confirmed' -and $job.Status -notin @('Failed', 'Awaiting remote confirmation') -and $job.Status -notlike 'Needs attention*') {
                    $job.Status = 'Verifying remote file'
                    $job.VerificationStatus = 'Verifying remote file'
                    $cleanItemName = [System.IO.Path]::GetFileName([string]$job.SourcePath.Replace('/', '\').TrimEnd('\'))
                    $destItemName = if ($cleanItemName) { $cleanItemName } else { [string]$job.SourcePath }
                    $destFullPath = if ($job.DestinationPath) { Normalize-CloudPath "$($job.DestinationPath)/$destItemName" } else { $destItemName }
                    $localSource = [string](Get-CloudTransferFieldValue $job 'SourcePath')
                    $vRes = Test-RemoteCloudFileVerification -Account $job.DestinationAccount -RemotePath $destFullPath -ExpectedSizeBytes ([int64]$job.TotalBytes) -LocalSourcePath $localSource
                    if ($vRes -and $vRes['Verified']) {
                        $job.Status = 'Remotely confirmed'
                        $job.VerificationStatus = 'Remotely confirmed'
                        $job.Percentage = 100.0
                        $job.EtaSeconds = 0
                        if ($vRes.Contains('RemoteHash')) {
                            $job['RemoteHash'] = [string]$vRes['RemoteHash']
                        }
                        if ($vRes.Contains('VerificationType')) {
                            $job['VerificationType'] = [string]$vRes['VerificationType']
                        }
                    } else {
                        $job.Status = 'Awaiting remote confirmation'
                        $job.VerificationStatus = 'Awaiting remote confirmation'
                        $job.LastError = if ($vRes -and $vRes['Reason']) { [string]$vRes['Reason'] } else { 'Remote state is temporarily unknown.' }
                    }
                }
            } else {
                if ($job.Status -ne 'Cancelled') {
                    $job.Status = 'Failed'
                    $job.VerificationStatus = 'Failed'
                    if (-not $job.LastError) {
                        $lastErr = if ($job.RecentErrors -and $job.RecentErrors.Count -gt 0) { [string]$job.RecentErrors[-1] } else { '' }
                        $job.LastError = if ($lastErr) { $lastErr } else { "Process exited with code $($proc.ExitCode)" }
                    }
                }
            }
        }
    }

    $isLoopback = if ($job.Contains('IsLoopbackStaging')) { [bool]$job.IsLoopbackStaging } else { $false }
    $speedFmt = Format-TransferSpeed $job.SmoothedSpeed
    $throughputFmt = Format-TransferThroughput -BytesPerSec $job.SmoothedSpeed -IsLoopbackStaging $isLoopback
    $etaFmt = Format-EtaTimeSpan $job.EtaSeconds

    return [ordered]@{
        JobId = $job.JobId
        Status = $job.Status
        VerificationStatus = $job.VerificationStatus
        IsPaused = $job.IsPaused
        Mode = $job.Mode
        IsServerSide = $job.IsServerSide
        IsLoopbackStaging = $isLoopback
        SourceAccount = if ($job.SourceAccount) {
            $name = [string](Get-CloudTransferFieldValue $job.SourceAccount 'DisplayName')
            if ([string]::IsNullOrWhiteSpace($name)) { $name = [string](Get-CloudTransferFieldValue $job.SourceAccount 'Id') }
            $name
        } else { '' }
        DestinationAccount = if ($job.DestinationAccount) {
            $name = [string](Get-CloudTransferFieldValue $job.DestinationAccount 'DisplayName')
            if ([string]::IsNullOrWhiteSpace($name)) { $name = [string](Get-CloudTransferFieldValue $job.DestinationAccount 'Id') }
            $name
        } else { '' }
        SourcePath = $job.SourcePath
        DestinationPath = $job.DestinationPath
        BytesTransferred = $job.BytesTransferred
        TotalBytes = $job.TotalBytes
        Percentage = $job.Percentage
        SpeedFormatted = $speedFmt
        ThroughputFormatted = $throughputFmt
        EtaFormatted = $etaFmt
        SmoothedSpeed = $job.SmoothedSpeed
        AverageSpeed = $job.AverageSpeed
        EtaSeconds = $job.EtaSeconds
        StartTime = $job.StartTime
        EndTime = $job.EndTime
        LastError = $job.LastError
        RemoteHash = [string](Get-CloudTransferFieldValue $job 'RemoteHash')
        VerificationType = [string](Get-CloudTransferFieldValue $job 'VerificationType')
        RecentLogs = @($job.RecentLogs)
        RecentErrors = @($job.RecentErrors)
    }
}

function Suspend-CloudTransfer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$JobId
    )

    if (-not $script:ActiveTransferJobs.ContainsKey($JobId)) {
        return $false
    }

    $job = $script:ActiveTransferJobs[$JobId]
    if ($job.Process -and -not $job.Process.HasExited) {
        try {
            [Win32ProcessControl]::NtSuspendProcess($job.Process.Handle) | Out-Null
            $job.IsPaused = $true
            $job.Status = 'Paused'
            return $true
        } catch { }
    }
    return $false
}

function Resume-CloudTransfer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$JobId
    )

    if (-not $script:ActiveTransferJobs.ContainsKey($JobId)) {
        return $false
    }

    $job = $script:ActiveTransferJobs[$JobId]
    if ($job.Process -and -not $job.Process.HasExited) {
        try {
            [Win32ProcessControl]::NtResumeProcess($job.Process.Handle) | Out-Null
            $job.IsPaused = $false
            $job.Status = 'Running'
            return $true
        } catch { }
    }
    return $false
}

function Stop-CloudTransfer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$JobId
    )

    if (-not $script:ActiveTransferJobs.ContainsKey($JobId)) {
        return $false
    }

    $job = $script:ActiveTransferJobs[$JobId]
    $job.Status = 'Cancelling'
    $job.VerificationStatus = 'Cancelling'

    if ($job.Process -and -not $job.Process.HasExited) {
        try {
            # Resume first if suspended so kill signal terminates it cleanly
            if ($job.IsPaused) {
                try { [Win32ProcessControl]::NtResumeProcess($job.Process.Handle) | Out-Null } catch { }
            }
            $job.Process.Kill()
            $job.Process.WaitForExit(3000) | Out-Null
        } catch { }
    }

    $job.Status = 'Cancelled'
    $job.VerificationStatus = 'Cancelled'
    $job.EndTime = [DateTime]::UtcNow
    return $true
}

# ==============================================================================
# ERROR CLASSIFICATION
# ==============================================================================

function Test-IsPermanentTransferError {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string]$ErrorMessage = ''
    )

    if ([string]::IsNullOrWhiteSpace($ErrorMessage)) { return $false }
    if ($ErrorMessage -match '(?i)(quota exceeded|quotaExceeded|rateLimitExceeded|userRateLimitExceeded|resource_exhausted|too many requests|HTTP 429)') {
        return $false
    }
    if ($ErrorMessage -match '(?i)(invalid_grant|invalid credentials|unauthorized|authentication failed|permission denied|exceeds.*TeraBox.*plan limit|PlanFileLimit|403 Forbidden|404 Not Found|invalid character|file name too long|access denied|is a directory|illegal character|cannot find the path)') {
        return $true
    }
    return $false
}

function Get-TransferRetryDelaySeconds {
    [CmdletBinding()]
    param(
        [int]$RetryCount = 0,
        [string]$ErrorMessage = ''
    )

    if ($ErrorMessage -match '(?i)Retry-After\s*[:=]\s*(\d+)') {
        return [Math]::Max(1.0, [Math]::Min(3600.0, [double]$Matches[1]))
    }
    $exponent = [Math]::Max(0, [Math]::Min(9, $RetryCount))
    $delay = [Math]::Min(300.0, [Math]::Pow(2.0, $exponent))
    if ($RetryCount -ge 1) {
        $delay = [Math]::Max(10.0, $delay)
    }
    return $delay
}

# ==============================================================================
# DURABLE QUEUE PERSISTENCE (transfer-jobs.json)
# ==============================================================================

function ConvertTo-TransferAccountSnapshot {
    [CmdletBinding()]
    param([AllowNull()][object]$Account)

    if ($null -eq $Account) { return @{} }
    $snapshot = @{}
    $entries = if ($Account -is [System.Collections.IDictionary]) {
        $Account.GetEnumerator() | ForEach-Object { @{ Name = [string]$_.Key; Value = $_.Value } }
    } else {
        $Account.PSObject.Properties | ForEach-Object { @{ Name = [string]$_.Name; Value = $_.Value } }
    }
    foreach ($entry in $entries) {
        if ($entry.Name -match '(?i)(token|secret|password|pass|cookie|ndus|ndut|authorization|credential|private.?key)') { continue }
        $value = $entry.Value
        if ($null -eq $value -or $value -is [string] -or $value.GetType().IsValueType) {
            $snapshot[$entry.Name] = $value
        } elseif ($value -is [System.Collections.IDictionary] -or $value -is [pscustomobject]) {
            $snapshot[$entry.Name] = ConvertTo-TransferAccountSnapshot -Account $value
        } elseif ($value -is [System.Array] -or $value -is [System.Collections.IList]) {
            $safeItems = [System.Collections.Generic.List[object]]::new()
            foreach ($child in $value) {
                if ($child -is [System.Collections.IDictionary] -or $child -is [pscustomobject]) {
                    $safeItems.Add((ConvertTo-TransferAccountSnapshot -Account $child))
                } elseif ($null -eq $child -or $child -is [string] -or $child.GetType().IsValueType) {
                    $safeItems.Add($child)
                }
            }
            $snapshot[$entry.Name] = $safeItems.ToArray()
        }
    }
    return $snapshot
}

function Resolve-TransferAccountSnapshot {
    [CmdletBinding()]
    param([AllowNull()][object]$Snapshot)

    if ($null -eq $Snapshot) { return @{} }
    $accountId = [string](Get-CloudTransferFieldValue $Snapshot 'Id')
    if ($accountId -and (Get-Command Get-CloudAccount -ErrorAction SilentlyContinue)) {
        try {
            $storedAccount = Get-CloudAccount -AccountId $accountId
            if ($storedAccount) { return $storedAccount }
        } catch { }
    }
    if ($Snapshot -is [System.Collections.IDictionary]) { return $Snapshot }
    $ht = @{}
    if ($Snapshot -is [pscustomobject]) {
        foreach ($p in $Snapshot.PSObject.Properties) { $ht[$p.Name] = $p.Value }
        return $ht
    }
    return $Snapshot
}

function Set-TransferStateInitializedMarker {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$QueuePath)

    $markerPath = "$QueuePath.initialized"
    if (Test-Path -LiteralPath $markerPath -PathType Leaf) { return $true }
    $markerDir = [System.IO.Path]::GetDirectoryName($markerPath)
    if ($markerDir -and -not (Test-Path -LiteralPath $markerDir -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($markerDir)
    }
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($markerPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
        $bytes = [System.Text.Encoding]::UTF8.GetBytes("NSCloudDrive transfer state initialized `n$([DateTime]::UtcNow.ToString('o'))`n")
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
        return $true
    } catch [System.IO.IOException] {
        if (Test-Path -LiteralPath $markerPath -PathType Leaf) { return $true }
        throw
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

function ConvertTo-TransferUtcTimestampString {
    [CmdletBinding()]
    param([AllowNull()][object]$Value)

    if ($null -eq $Value) { return '' }
    if ($Value -is [DateTime]) { return ([DateTime]$Value).ToUniversalTime().ToString('o') }
    $raw = [string]$Value
    if ([string]::IsNullOrWhiteSpace($raw)) { return '' }
    $parsed = [DateTime]::MinValue
    if ([DateTime]::TryParse($raw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed)) {
        return $parsed.ToUniversalTime().ToString('o')
    }
    if ([DateTime]::TryParse($raw, [System.Globalization.CultureInfo]::CurrentCulture, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$parsed)) {
        return $parsed.ToUniversalTime().ToString('o')
    }
    return $raw
}

function Save-DurableTransferQueueCore {
    [CmdletBinding()]
    param(
        [string]$FilePath = ''
    )

    $targetFile = if ($FilePath) { $FilePath } else { Get-TransferQueueFilePath }
    $targetDir = [System.IO.Path]::GetDirectoryName($targetFile)
    if (-not [string]::IsNullOrEmpty($targetDir) -and -not (Test-Path -LiteralPath $targetDir)) {
        [void][System.IO.Directory]::CreateDirectory($targetDir)
    }

    $jobsList = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($item in @($script:CloudTransferQueue)) {
        $jId = if ($item.ContainsKey('JobId') -and $item['JobId']) { [string]$item['JobId'] } else { [string]$item['QueueId'] }
        $qId = if ($item.ContainsKey('QueueId') -and $item['QueueId']) { [string]$item['QueueId'] } else { $jId }

        $nextRetryStr = $null
        if ($item.ContainsKey('NextRetryUtc') -and ($item['NextRetryUtc'] -is [DateTime]) -and ($item['NextRetryUtc'] -gt [DateTime]::MinValue)) {
            $nextRetryStr = ([DateTime]$item['NextRetryUtc']).ToString('o')
        }
        $enqueuedStr = if ($item.ContainsKey('EnqueuedUtc') -and ($item['EnqueuedUtc'] -is [DateTime])) { ([DateTime]$item['EnqueuedUtc']).ToString('o') } else { [DateTime]::UtcNow.ToString('o') }
        $startedStr = if ($item.ContainsKey('StartedUtc') -and ($item['StartedUtc'] -is [DateTime])) { ([DateTime]$item['StartedUtc']).ToString('o') } else { $null }
        $completedStr = if ($item.ContainsKey('CompletedUtc') -and ($item['CompletedUtc'] -is [DateTime])) { ([DateTime]$item['CompletedUtc']).ToString('o') } else { $null }
        $lastProgStr = if ($item.ContainsKey('LastProgressUtc') -and ($item['LastProgressUtc'] -is [DateTime])) { ([DateTime]$item['LastProgressUtc']).ToString('o') } else { $null }
        $leaseStr = if ($item.ContainsKey('WorkerLeaseUtc') -and ($item['WorkerLeaseUtc'] -is [DateTime])) { ([DateTime]$item['WorkerLeaseUtc']).ToString('o') } else { $null }

        # Persist the resolved operation even for legacy records that predate it.
        $jobOperation = Get-CloudTransferJobOperation -Job $item
        $storedOperationType = if ($item.ContainsKey('OperationType') -and $item['OperationType']) { [string]$item['OperationType'] } elseif ($jobOperation.IsValid) { [string]$jobOperation.OperationType } else { 'Unknown' }
        $storedDirection = if ($item.ContainsKey('Direction') -and $item['Direction']) { [string]$item['Direction'] } elseif ($jobOperation.IsValid) { [string]$jobOperation.Direction } else { 'Unknown' }

        $jH = [ordered]@{
            JobId = $jId
            QueueId = $qId
            BatchId = if ($item.ContainsKey('BatchId')) { [string]$item['BatchId'] } else { '' }
            BatchName = if ($item.ContainsKey('BatchName')) { [string]$item['BatchName'] } else { '' }
            TransferKey = if ($item.ContainsKey('TransferKey')) { [string]$item['TransferKey'] } else { '' }
            OperationType = $storedOperationType
            Direction = $storedDirection
            SourceProvider = if ($item.ContainsKey('SourceProvider')) { [string]$item['SourceProvider'] } else { [string]$jobOperation.SourceProvider }
            DestinationProvider = if ($item.ContainsKey('DestinationProvider')) { [string]$item['DestinationProvider'] } else { [string]$jobOperation.DestinationProvider }
            SourceAccountId = if ($item.ContainsKey('SourceAccountId')) { [string]$item['SourceAccountId'] } else { [string]$jobOperation.SourceAccountId }
            DestinationAccountId = if ($item.ContainsKey('DestinationAccountId')) { [string]$item['DestinationAccountId'] } else { [string]$jobOperation.DestinationAccountId }
            Origin = if ($item.ContainsKey('Origin')) { [string]$item['Origin'] } else { 'Legacy' }
            PreviousJobId = if ($item.ContainsKey('PreviousJobId')) { [string]$item['PreviousJobId'] } else { '' }
            ReconciliationStatus = if ($item.ContainsKey('ReconciliationStatus')) { [string]$item['ReconciliationStatus'] } else { 'None' }
            StatusBeforeReconciliation = if ($item.ContainsKey('StatusBeforeReconciliation')) { [string]$item['StatusBeforeReconciliation'] } else { '' }
            # Staged-cache adoption linkage. Without these fields a restart would lose
            # the evidence needed to match a confirmed upload to its staged revision.
            StagedSourcePath = if ($item.ContainsKey('StagedSourcePath')) { [string]$item['StagedSourcePath'] } else { '' }
            StagedSourceLastWriteUtc = if ($item.ContainsKey('StagedSourceLastWriteUtc')) { ConvertTo-TransferUtcTimestampString $item['StagedSourceLastWriteUtc'] } else { '' }
            StagedSourceSha256 = if ($item.ContainsKey('StagedSourceSha256')) { [string]$item['StagedSourceSha256'] } else { '' }
            StagedMetadataSha256 = if ($item.ContainsKey('StagedMetadataSha256')) { [string]$item['StagedMetadataSha256'] } else { '' }
            StagedCleanupRetryAfterUtc = if ($item.ContainsKey('StagedCleanupRetryAfterUtc')) { ConvertTo-TransferUtcTimestampString $item['StagedCleanupRetryAfterUtc'] } else { '' }
            ClearWhenStagedCleanupCompletes = if ($item.ContainsKey('ClearWhenStagedCleanupCompletes')) { [bool]$item['ClearWhenStagedCleanupCompletes'] } else { $false }
            RecoveredFromVfsCache = if ($item.ContainsKey('RecoveredFromVfsCache')) { [bool]$item['RecoveredFromVfsCache'] } else { $false }
            StagedCleanupStatus = if ($item.ContainsKey('StagedCleanupStatus')) { [string]$item['StagedCleanupStatus'] } elseif ($item.ContainsKey('RecoveredFromVfsCache') -and [bool]$item['RecoveredFromVfsCache']) { 'Pending' } else { 'NotRequired' }
            RecoveryBatchId = if ($item.ContainsKey('RecoveryBatchId')) { [string]$item['RecoveryBatchId'] } else { '' }
            AccountId = if ($item.ContainsKey('AccountId')) { [string]$item['AccountId'] } else { '' }
            ProviderId = if ($item.ContainsKey('ProviderId')) { [string]$item['ProviderId'] } else { '' }
            SourcePath = if ($item.ContainsKey('SourcePath')) { [string]$item['SourcePath'] } else { '' }
            DestinationPath = if ($item.ContainsKey('DestinationPath')) { [string]$item['DestinationPath'] } else { '' }
            DestinationFilePath = if ($item.ContainsKey('DestinationFilePath')) { [string]$item['DestinationFilePath'] } else { '' }
            DestinationDirectory = if ($item.ContainsKey('DestinationDirectory')) { [string]$item['DestinationDirectory'] } else { '' }
            RelativePath = if ($item.ContainsKey('RelativePath')) { [string]$item['RelativePath'] } else { '' }
            FileName = if ($item.ContainsKey('FileName')) { [string]$item['FileName'] } else { '' }
            FileSizeBytes = if ($item.ContainsKey('FileSizeBytes')) { [int64]$item['FileSizeBytes'] } else { 0L }
            BytesTransferred = if ($item.ContainsKey('BytesTransferred')) { [int64]$item['BytesTransferred'] } else { 0L }
            Status = if ($item.ContainsKey('Status')) { [string]$item['Status'] } else { 'Queued' }
            RetryCount = if ($item.ContainsKey('RetryCount')) { [int]$item['RetryCount'] } else { 0 }
            VerificationRetryCount = if ($item.ContainsKey('VerificationRetryCount')) { [int]$item['VerificationRetryCount'] } else { 0 }
            MaxRetries = if ($item.ContainsKey('MaxRetries')) { [int]$item['MaxRetries'] } else { 3 }
            NextRetryUtc = $nextRetryStr
            LastError = if ($item.ContainsKey('LastError')) { [string]$item['LastError'] } else { '' }
            EnqueuedUtc = $enqueuedStr
            SourceLastWriteUtc = if ($item.ContainsKey('SourceLastWriteUtc')) { ConvertTo-TransferUtcTimestampString $item['SourceLastWriteUtc'] } else { '' }
            StartedUtc = $startedStr
            CompletedUtc = $completedStr
            LastProgressUtc = $lastProgStr
            WorkerPid = if ($item.ContainsKey('WorkerPid')) { [int]$item['WorkerPid'] } else { 0 }
            WorkerLeaseUtc = $leaseStr
            BandwidthLimit = if ($item.ContainsKey('BandwidthLimit')) { [string]$item['BandwidthLimit'] } else { '' }
            ConflictAction = if ($item.ContainsKey('ConflictAction')) { [string]$item['ConflictAction'] } else { 'Skip' }
            IsMove = if ($item.ContainsKey('IsMove')) { [bool]$item['IsMove'] } else { $false }
            Percentage = if ($item.ContainsKey('Percentage')) { [double]$item['Percentage'] } else { 0.0 }
            SmoothedSpeed = if ($item.ContainsKey('SmoothedSpeed')) { [double]$item['SmoothedSpeed'] } else { 0.0 }
            EtaSeconds = if ($item.ContainsKey('EtaSeconds') -and $null -ne $item['EtaSeconds']) { [int]$item['EtaSeconds'] } else { $null }
            SourceAccount = if ($item.ContainsKey('SourceAccount')) { ConvertTo-TransferAccountSnapshot -Account $item['SourceAccount'] } else { @{} }
            DestinationAccount = if ($item.ContainsKey('DestinationAccount')) { ConvertTo-TransferAccountSnapshot -Account $item['DestinationAccount'] } else { @{} }
        }
        $jobsList.Add($jH)
    }

    $activeBatchId = ''
    foreach ($j in $jobsList) {
        if ($j['BatchId'] -and $j['Status'] -notin @('Completed and remotely confirmed', 'Failed', 'Cancelled')) {
            $activeBatchId = [string]$j['BatchId']
            break
        }
    }

    # Capture settlement evidence before the caller can drop completed jobs.
    Update-CloudTransferSettledStagedLedger -Jobs @($script:CloudTransferQueue)

    $payload = [ordered]@{
        Version = '2.0'
        LastUpdatedUtc = [DateTime]::UtcNow.ToString('o')
        ActiveBatchId = $activeBatchId
        Jobs = $jobsList.ToArray()
        SettledStagedRevisions = @($script:CloudTransferSettledStaged.GetEnumerator() | ForEach-Object {
            [ordered]@{
                Identity     = [string]$_.Key
                Size         = [int64]$_.Value.Size
                LastWriteUtc = [string]$_.Value.LastWriteUtc
                ConfirmedUtc = [string]$_.Value.ConfirmedUtc
            }
        })
    }

    if (([System.Management.Automation.PSTypeName]'NSCloudDrive.QueueFastIO').Type) {
        try {
            $json = [NSCloudDrive.QueueFastIO]::FastSerialize($payload)
        } catch {
            # Windows PowerShell 5.1 can surface some provider-supplied extended
            # property values that JavaScriptSerializer cannot handle, while the
            # PowerShell serializer safely writes the normalized queue DTO. Keep
            # the fast path for normal payloads and fall back only on this error.
            try {
                $json = ConvertTo-Json -InputObject $payload -Depth 10
            } catch {
                throw "The durable transfer queue could not be serialized by either serializer. Fast serializer: $($_.Exception.Message)"
            }
        }
    } else {
        $json = ConvertTo-Json -InputObject $payload -Depth 10
    }

    # Write in the destination directory so replacement stays on one volume.
    $tmpFile = "$targetFile.$([Guid]::NewGuid().ToString('N')).tmp"
    $backupFile = "$targetFile.bak.$([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')).$([Guid]::NewGuid().ToString('N'))"
    try {
        [System.IO.File]::WriteAllText($tmpFile, $json, [System.Text.Encoding]::UTF8)
        if (Test-Path -LiteralPath $targetFile) {
            $existingIsValid = $false
            try {
                $existing = [System.IO.File]::ReadAllText($targetFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
                $existingIsValid = ($existing -and $existing.PSObject.Properties['Jobs'])
            } catch { }

            if ($existingIsValid) {
                # File.Replace creates this versioned backup and swaps the new file
                # atomically. Backups are retained so a prior valid state is recoverable.
            } else {
                $backupIsValid = $false
                $backupCandidates = @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetDirectoryName($targetFile)) -Filter (([System.IO.Path]::GetFileName($targetFile)) + '.bak.*') -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending)
                foreach ($backupCandidate in $backupCandidates) {
                    try {
                        $backup = [System.IO.File]::ReadAllText($backupCandidate.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
                        if ($backup -and $backup.PSObject.Properties['Jobs']) { $backupIsValid = $true; break }
                    } catch { }
                }
                if (-not $backupIsValid -and (Test-Path -LiteralPath "$targetFile.bak" -PathType Leaf)) {
                    try {
                        $backup = [System.IO.File]::ReadAllText("$targetFile.bak", [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
                        $backupIsValid = ($backup -and $backup.PSObject.Properties['Jobs'])
                    } catch { }
                }
                if (-not $backupIsValid) {
                    throw "Refusing to replace unreadable transfer state without a valid backup: $targetFile"
                }
                $corruptFile = "$targetFile.corrupt.$([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')).$([Guid]::NewGuid().ToString('N'))"
                $backupFile = $corruptFile
            }
            # File.Replace is atomic on the supported local Windows filesystems. If it fails,
            # keep the old primary and backup and report the persistence failure.
            [System.IO.File]::Replace($tmpFile, $targetFile, $backupFile)
        } else {
            [System.IO.File]::Move($tmpFile, $targetFile)
        }
        if (([System.Management.Automation.PSTypeName]'NSCloudDrive.QueueFastIO').Type) {
            try { [NSCloudDrive.QueueFastIO]::PruneBackups([System.IO.Path]::GetDirectoryName($targetFile), [System.IO.Path]::GetFileName($targetFile), 3) } catch { }
        }
        Set-TransferStateInitializedMarker -QueuePath $targetFile | Out-Null
        return $true
    } finally {
        if (Test-Path -LiteralPath $tmpFile) {
            try { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
}

function Save-DurableTransferQueue {
    [CmdletBinding()]
    param([string]$FilePath = '')

    $queueRoot = $null
    $lockTaken = $false
    try {
        if ($null -ne $script:CloudTransferQueue -and $script:CloudTransferQueue.SyncRoot) {
            $queueRoot = $script:CloudTransferQueue.SyncRoot
            [System.Threading.Monitor]::Enter($queueRoot)
            $lockTaken = $true
        }
        return Save-DurableTransferQueueCore -FilePath $FilePath
    } finally {
        if ($lockTaken) { [System.Threading.Monitor]::Exit($queueRoot) }
    }
}

function Load-DurableTransferQueue {
    [CmdletBinding()]
    param(
        [string]$FilePath = ''
    )

    $targetFile = if ($FilePath) { $FilePath } else { Get-TransferQueueFilePath }
    $candidates = @()
    if (Test-Path -LiteralPath $targetFile -PathType Leaf) { $candidates += $targetFile }
    if (Test-Path -LiteralPath "$targetFile.bak" -PathType Leaf) { $candidates += "$targetFile.bak" }
    $versionedBackups = @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetDirectoryName($targetFile)) -Filter (([System.IO.Path]::GetFileName($targetFile)) + '.bak.*') -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending)
    foreach ($versionedBackup in $versionedBackups) { $candidates += $versionedBackup.FullName }
    if ($candidates.Count -eq 0) {
        $markerPath = "$targetFile.initialized"
        if (Test-Path -LiteralPath $markerPath -PathType Leaf) {
            throw "Transfer state is missing even though this installation previously initialized it. Queue and backups were not recreated: $targetFile"
        }
        # Persist an empty v2.0 snapshot on first run so subsequent launches with
        # zero transfers load cleanly instead of tripping the state-loss marker.
        $targetDir = [System.IO.Path]::GetDirectoryName($targetFile)
        if (-not [string]::IsNullOrEmpty($targetDir) -and -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
            [void][System.IO.Directory]::CreateDirectory($targetDir)
        }
        $emptyPayload = [ordered]@{
            Version = '2.0'
            LastUpdatedUtc = [DateTime]::UtcNow.ToString('o')
            ActiveBatchId = ''
            Jobs = @()
            SettledStagedRevisions = @()
        }
        $emptyJson = ConvertTo-Json -InputObject $emptyPayload -Depth 4
        $tmpInitFile = "$targetFile.$([Guid]::NewGuid().ToString('N')).init.tmp"
        try {
            [System.IO.File]::WriteAllText($tmpInitFile, $emptyJson, [System.Text.Encoding]::UTF8)
            [System.IO.File]::Move($tmpInitFile, $targetFile)
        } finally {
            if (Test-Path -LiteralPath $tmpInitFile -PathType Leaf) {
                try { Remove-Item -LiteralPath $tmpInitFile -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        Set-TransferStateInitializedMarker -QueuePath $targetFile | Out-Null
        return 0
    }

    $parsed = $null
    $selectedFile = ''
    $readErrors = [System.Collections.Generic.List[string]]::new()
    $fastLoadedJobs = $null
    foreach ($candidate in $candidates) {
        try {
            if (([System.Management.Automation.PSTypeName]'NSCloudDrive.QueueFastIO').Type) {
                $dict = [NSCloudDrive.QueueFastIO]::ReadAndValidateJson($candidate)
                $fastLoaded = [NSCloudDrive.QueueFastIO]::ParseJobsFromDictionary($dict)
                $parsed = $dict
                $fastLoadedJobs = $fastLoaded
                $selectedFile = $candidate
                break
            } else {
                $jsonText = [System.IO.File]::ReadAllText($candidate, [System.Text.Encoding]::UTF8)
                if ([string]::IsNullOrWhiteSpace($jsonText)) { throw 'State file is empty.' }
                $candidatePayload = $jsonText | ConvertFrom-Json -ErrorAction Stop
                if (-not $candidatePayload -or -not $candidatePayload.PSObject.Properties['Jobs']) {
                    throw 'State file has no Jobs collection.'
                }
                if ($candidatePayload.Jobs -isnot [System.Array] -and $candidatePayload.Jobs -isnot [System.Collections.IList]) {
                    throw 'State file Jobs collection is not an array.'
                }
                if ($candidatePayload.PSObject.Properties['Version'] -and [string]$candidatePayload.Version -notin @('1.0', '2.0')) {
                    throw "Unsupported transfer-state schema version '$($candidatePayload.Version)'."
                }
                $parsed = $candidatePayload
                $selectedFile = $candidate
                break
            }
        } catch {
            $readErrors.Add((Split-Path -Leaf $candidate) + ': ' + $_.Exception.Message)
        }
    }
    if (-not $parsed) {
        throw "Unable to read durable transfer state. Primary and backup were preserved. $($readErrors -join '; ')"
    }
    if ($selectedFile -ne $targetFile -and (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue)) {
        try { Write-NSCloudLog -Severity 'Warning' -Operation 'transfer-state-recovery' -Message 'Primary transfer state was unreadable; loaded the preserved backup.' } catch { }
    }

    # Build the complete replacement in isolation. A malformed record must not leave a partial queue.
    $loadedItems = [System.Collections.Generic.List[hashtable]]::new()
    $loadedCount = 0

    if ($fastLoadedJobs -is [System.Collections.Generic.List[hashtable]]) {
        foreach ($item in $fastLoadedJobs) {
            $op = if ($item.ContainsKey('OperationType')) { [string]$item['OperationType'] } else { '' }
            $dir = if ($item.ContainsKey('Direction')) { [string]$item['Direction'] } else { '' }
            if ([string]::IsNullOrWhiteSpace($op) -or $op -eq 'Unknown' -or [string]::IsNullOrWhiteSpace($dir) -or $dir -eq 'Unknown' -or [string]$item['ReconciliationStatus'] -eq 'Required') {
                $srcAcc = Get-CloudTransferFieldValue $item 'SourceAccount'
                $dstAcc = Get-CloudTransferFieldValue $item 'DestinationAccount'
                if ($srcAcc) { $item['SourceAccount'] = Resolve-TransferAccountSnapshot -Snapshot $srcAcc }
                if ($dstAcc) { $item['DestinationAccount'] = Resolve-TransferAccountSnapshot -Snapshot $dstAcc }

                $jobOperation = Get-CloudTransferJobOperation -Job $item
                if ($jobOperation.IsValid) {
                    if ([string]::IsNullOrWhiteSpace([string]$item['OperationType']) -or [string]$item['OperationType'] -eq 'Unknown') {
                        $item['OperationType'] = [string]$jobOperation.OperationType
                    }
                    if ([string]::IsNullOrWhiteSpace([string]$item['Direction']) -or [string]$item['Direction'] -eq 'Unknown') {
                        $item['Direction'] = [string]$jobOperation.Direction
                    }
                    if ([string]::IsNullOrWhiteSpace([string]$item['SourceProvider'])) { $item['SourceProvider'] = [string]$jobOperation.SourceProvider }
                    if ([string]::IsNullOrWhiteSpace([string]$item['DestinationProvider'])) { $item['DestinationProvider'] = [string]$jobOperation.DestinationProvider }
                    if ([string]::IsNullOrWhiteSpace([string]$item['SourceAccountId'])) { $item['SourceAccountId'] = [string]$jobOperation.SourceAccountId }
                    if ([string]::IsNullOrWhiteSpace([string]$item['DestinationAccountId'])) { $item['DestinationAccountId'] = [string]$jobOperation.DestinationAccountId }
                    if ([string]$item['ReconciliationStatus'] -eq 'Required' -and [string]$item['StatusBeforeReconciliation']) {
                        $item['Status'] = [string]$item['StatusBeforeReconciliation']
                        $item['StatusBeforeReconciliation'] = ''
                        $item['ReconciliationStatus'] = 'None'
                        $item['LastError'] = ''
                    }
                } else {
                    $isBothLocal = [string]$jobOperation.Reason -match '(?i)both local'
                    if (-not $isBothLocal) {
                        $terminalStatuses = @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded')
                        if ([string]$item['Status'] -notin $terminalStatuses) {
                            if ([string]::IsNullOrWhiteSpace([string]$item['StatusBeforeReconciliation'])) {
                                $item['StatusBeforeReconciliation'] = [string]$item['Status']
                            }
                            $item['Status'] = 'Needs reconciliation: operation unresolved'
                            $item['ReconciliationStatus'] = 'Required'
                            $item['LastError'] = [string]$jobOperation.Reason
                            $item['WorkerPid'] = 0
                            $item['WorkerLeaseUtc'] = $null
                            $item['JobId'] = ''
                        }
                    }
                }
            } else {
                $srcAcc = Get-CloudTransferFieldValue $item 'SourceAccount'
                $dstAcc = Get-CloudTransferFieldValue $item 'DestinationAccount'
                if ($srcAcc -and $srcAcc -isnot [System.Collections.IDictionary]) { $item['SourceAccount'] = Resolve-TransferAccountSnapshot -Snapshot $srcAcc }
                if ($dstAcc -and $dstAcc -isnot [System.Collections.IDictionary]) { $item['DestinationAccount'] = Resolve-TransferAccountSnapshot -Snapshot $dstAcc }
            }
            $loadedItems.Add($item)
            $loadedCount++
        }
    } else {
        foreach ($j in @($parsed.Jobs)) {
        $jId = if ($j.PSObject.Properties['JobId'] -and $j.JobId) { [string]$j.JobId } elseif ($j.PSObject.Properties['QueueId'] -and $j.QueueId) { [string]$j.QueueId } else { throw 'Transfer record has no stable JobId or QueueId.' }
        $qId = if ($j.PSObject.Properties['QueueId'] -and $j.QueueId) { [string]$j.QueueId } else { $jId }

        $srcAcc = @{}
        if ($j.PSObject.Properties['SourceAccount'] -and $j.SourceAccount) {
            if ($j.SourceAccount -is [System.Collections.IDictionary]) {
                $srcAcc = [hashtable]$j.SourceAccount
            } else {
                foreach ($prop in $j.SourceAccount.PSObject.Properties) {
                    $srcAcc[$prop.Name] = $prop.Value
                }
            }
        }
        $dstAcc = @{}
        if ($j.PSObject.Properties['DestinationAccount'] -and $j.DestinationAccount) {
            if ($j.DestinationAccount -is [System.Collections.IDictionary]) {
                $dstAcc = [hashtable]$j.DestinationAccount
            } else {
                foreach ($prop in $j.DestinationAccount.PSObject.Properties) {
                    $dstAcc[$prop.Name] = $prop.Value
                }
            }
        }

        $nextRetry = [DateTime]::MinValue
        if ($j.PSObject.Properties['NextRetryUtc'] -and $j.NextRetryUtc) {
            try { $nextRetry = [DateTime]::Parse([string]$j.NextRetryUtc).ToUniversalTime() } catch { }
        }
        $enqueued = [DateTime]::UtcNow
        if ($j.PSObject.Properties['EnqueuedUtc'] -and $j.EnqueuedUtc) {
            try { $enqueued = [DateTime]::Parse([string]$j.EnqueuedUtc).ToUniversalTime() } catch { }
        }
        $started = $null
        if ($j.PSObject.Properties['StartedUtc'] -and $j.StartedUtc) {
            try { $started = [DateTime]::Parse([string]$j.StartedUtc).ToUniversalTime() } catch { }
        }
        $completed = $null
        if ($j.PSObject.Properties['CompletedUtc'] -and $j.CompletedUtc) {
            try { $completed = [DateTime]::Parse([string]$j.CompletedUtc).ToUniversalTime() } catch { }
        }
        $lastProg = $null
        if ($j.PSObject.Properties['LastProgressUtc'] -and $j.LastProgressUtc) {
            try { $lastProg = [DateTime]::Parse([string]$j.LastProgressUtc).ToUniversalTime() } catch { }
        }
        $lease = $null
        if ($j.PSObject.Properties['WorkerLeaseUtc'] -and $j.WorkerLeaseUtc) {
            try { $lease = [DateTime]::Parse([string]$j.WorkerLeaseUtc).ToUniversalTime() } catch { }
        }

        $item = [hashtable]::Synchronized(@{
            JobId = $jId
            QueueId = $qId
            BatchId = if ($j.PSObject.Properties['BatchId'] -and $j.BatchId) { [string]$j.BatchId } else { '' }
            BatchName = if ($j.PSObject.Properties['BatchName'] -and $j.BatchName) { [string]$j.BatchName } else { '' }
            TransferKey = if ($j.PSObject.Properties['TransferKey'] -and $j.TransferKey) { [string]$j.TransferKey } else { '' }
            OperationType = if ($j.PSObject.Properties['OperationType'] -and $j.OperationType) { [string]$j.OperationType } else { '' }
            Direction = if ($j.PSObject.Properties['Direction'] -and $j.Direction) { [string]$j.Direction } else { '' }
            SourceProvider = if ($j.PSObject.Properties['SourceProvider'] -and $j.SourceProvider) { [string]$j.SourceProvider } else { '' }
            DestinationProvider = if ($j.PSObject.Properties['DestinationProvider'] -and $j.DestinationProvider) { [string]$j.DestinationProvider } else { '' }
            SourceAccountId = if ($j.PSObject.Properties['SourceAccountId'] -and $j.SourceAccountId) { [string]$j.SourceAccountId } else { '' }
            DestinationAccountId = if ($j.PSObject.Properties['DestinationAccountId'] -and $j.DestinationAccountId) { [string]$j.DestinationAccountId } else { '' }
            Origin = if ($j.PSObject.Properties['Origin'] -and $j.Origin) { [string]$j.Origin } else { 'Legacy' }
            PreviousJobId = if ($j.PSObject.Properties['PreviousJobId'] -and $j.PreviousJobId) { [string]$j.PreviousJobId } else { '' }
            ReconciliationStatus = if ($j.PSObject.Properties['ReconciliationStatus'] -and $j.ReconciliationStatus) { [string]$j.ReconciliationStatus } else { 'None' }
            StatusBeforeReconciliation = if ($j.PSObject.Properties['StatusBeforeReconciliation'] -and $j.StatusBeforeReconciliation) { [string]$j.StatusBeforeReconciliation } else { '' }
            StagedSourcePath = if ($j.PSObject.Properties['StagedSourcePath'] -and $j.StagedSourcePath) { [string]$j.StagedSourcePath } else { '' }
            StagedSourceLastWriteUtc = if ($j.PSObject.Properties['StagedSourceLastWriteUtc'] -and $j.StagedSourceLastWriteUtc) { ConvertTo-TransferUtcTimestampString $j.StagedSourceLastWriteUtc } else { '' }
            StagedSourceSha256 = if ($j.PSObject.Properties['StagedSourceSha256'] -and $j.StagedSourceSha256) { [string]$j.StagedSourceSha256 } else { '' }
            StagedMetadataSha256 = if ($j.PSObject.Properties['StagedMetadataSha256'] -and $j.StagedMetadataSha256) { [string]$j.StagedMetadataSha256 } else { '' }
            StagedCleanupRetryAfterUtc = if ($j.PSObject.Properties['StagedCleanupRetryAfterUtc'] -and $j.StagedCleanupRetryAfterUtc) { ConvertTo-TransferUtcTimestampString $j.StagedCleanupRetryAfterUtc } else { '' }
            ClearWhenStagedCleanupCompletes = if ($j.PSObject.Properties['ClearWhenStagedCleanupCompletes']) { [bool]$j.ClearWhenStagedCleanupCompletes } else { $false }
            RecoveredFromVfsCache = if ($j.PSObject.Properties['RecoveredFromVfsCache']) { [bool]$j.RecoveredFromVfsCache } else { $false }
            StagedCleanupStatus = if ($j.PSObject.Properties['StagedCleanupStatus'] -and $j.StagedCleanupStatus) { [string]$j.StagedCleanupStatus } elseif ($j.PSObject.Properties['RecoveredFromVfsCache'] -and [bool]$j.RecoveredFromVfsCache) { 'Pending' } else { 'NotRequired' }
            RecoveryBatchId = if ($j.PSObject.Properties['RecoveryBatchId'] -and $j.RecoveryBatchId) { [string]$j.RecoveryBatchId } else { '' }
            AccountId = if ($j.PSObject.Properties['AccountId'] -and $j.AccountId) { [string]$j.AccountId } else { '' }
            ProviderId = if ($j.PSObject.Properties['ProviderId'] -and $j.ProviderId) { [string]$j.ProviderId } else { '' }
            SourcePath = if ($j.PSObject.Properties['SourcePath'] -and $j.SourcePath) { [string]$j.SourcePath } else { '' }
            DestinationPath = if ($j.PSObject.Properties['DestinationPath'] -and $j.DestinationPath) { [string]$j.DestinationPath } else { '' }
            DestinationFilePath = if ($j.PSObject.Properties['DestinationFilePath'] -and $j.DestinationFilePath) { [string]$j.DestinationFilePath } else { '' }
            DestinationDirectory = if ($j.PSObject.Properties['DestinationDirectory'] -and $j.DestinationDirectory) { [string]$j.DestinationDirectory } else { '' }
            RelativePath = if ($j.PSObject.Properties['RelativePath'] -and $j.RelativePath) { [string]$j.RelativePath } else { '' }
            FileName = if ($j.PSObject.Properties['FileName'] -and $j.FileName) { [string]$j.FileName } else { '' }
            FileSizeBytes = if ($j.PSObject.Properties['FileSizeBytes']) { [int64]$j.FileSizeBytes } else { 0L }
            BytesTransferred = if ($j.PSObject.Properties['BytesTransferred']) { [int64]$j.BytesTransferred } else { 0L }
            Status = if ($j.PSObject.Properties['Status'] -and $j.Status) { [string]$j.Status } else { 'Queued' }
            RetryCount = if ($j.PSObject.Properties['RetryCount']) { [int]$j.RetryCount } else { 0 }
            VerificationRetryCount = if ($j.PSObject.Properties['VerificationRetryCount']) { [int]$j.VerificationRetryCount } else { 0 }
            MaxRetries = if ($j.PSObject.Properties['MaxRetries']) { [int]$j.MaxRetries } else { 3 }
            NextRetryUtc = $nextRetry
            LastError = if ($j.PSObject.Properties['LastError'] -and $j.LastError) { [string]$j.LastError } else { '' }
            EnqueuedUtc = $enqueued
            SourceLastWriteUtc = if ($j.PSObject.Properties['SourceLastWriteUtc'] -and $j.SourceLastWriteUtc) { ConvertTo-TransferUtcTimestampString $j.SourceLastWriteUtc } else { '' }
            StartedUtc = $started
            CompletedUtc = $completed
            LastProgressUtc = $lastProg
            WorkerPid = if ($j.PSObject.Properties['WorkerPid']) { [int]$j.WorkerPid } else { 0 }
            WorkerLeaseUtc = $lease
            BandwidthLimit = if ($j.PSObject.Properties['BandwidthLimit'] -and $j.BandwidthLimit) { [string]$j.BandwidthLimit } else { '' }
            ConflictAction = if ($j.PSObject.Properties['ConflictAction'] -and $j.ConflictAction) { [string]$j.ConflictAction } else { 'Skip' }
            IsMove = if ($j.PSObject.Properties['IsMove']) { [bool]$j.IsMove } else { $false }
            Percentage = if ($j.PSObject.Properties['Percentage']) { [double]$j.Percentage } else { 0.0 }
            SmoothedSpeed = if ($j.PSObject.Properties['SmoothedSpeed']) { [double]$j.SmoothedSpeed } else { 0.0 }
            EtaSeconds = if ($j.PSObject.Properties['EtaSeconds'] -and $null -ne $j.EtaSeconds) { [int]$j.EtaSeconds } else { $null }
            SourceAccount = Resolve-TransferAccountSnapshot -Snapshot $srcAcc
            DestinationAccount = Resolve-TransferAccountSnapshot -Snapshot $dstAcc
            RemoteHash = if ($j.PSObject.Properties['RemoteHash'] -and $j.RemoteHash) { [string]$j.RemoteHash } else { '' }
            VerificationType = if ($j.PSObject.Properties['VerificationType'] -and $j.VerificationType) { [string]$j.VerificationType } else { '' }
        })

        # Migration + fail-closed validation. Legacy records may predate the explicit
        # operation field; resolve it from the persisted account providers only. If an
        # endpoint provider is missing, the job is preserved but never scheduled with
        # a guessed direction.
        $jobOperation = Get-CloudTransferJobOperation -Job $item
        if ($jobOperation.IsValid) {
            if ([string]::IsNullOrWhiteSpace([string]$item['OperationType']) -or [string]$item['OperationType'] -eq 'Unknown') {
                $item['OperationType'] = [string]$jobOperation.OperationType
            }
            if ([string]::IsNullOrWhiteSpace([string]$item['Direction']) -or [string]$item['Direction'] -eq 'Unknown') {
                $item['Direction'] = [string]$jobOperation.Direction
            }
            if ([string]::IsNullOrWhiteSpace([string]$item['SourceProvider'])) { $item['SourceProvider'] = [string]$jobOperation.SourceProvider }
            if ([string]::IsNullOrWhiteSpace([string]$item['DestinationProvider'])) { $item['DestinationProvider'] = [string]$jobOperation.DestinationProvider }
            if ([string]::IsNullOrWhiteSpace([string]$item['SourceAccountId'])) { $item['SourceAccountId'] = [string]$jobOperation.SourceAccountId }
            if ([string]::IsNullOrWhiteSpace([string]$item['DestinationAccountId'])) { $item['DestinationAccountId'] = [string]$jobOperation.DestinationAccountId }
            if ([string]$item['ReconciliationStatus'] -eq 'Required' -and [string]$item['StatusBeforeReconciliation']) {
                # A previous load marked this record unresolved; the endpoints are now
                # complete again, so restore the preserved pre-reconciliation state.
                $item['Status'] = [string]$item['StatusBeforeReconciliation']
                $item['StatusBeforeReconciliation'] = ''
                $item['ReconciliationStatus'] = 'None'
                $item['LastError'] = ''
            }
        } else {
            # "Both local" is not a cloud operation, but local paths may be used as
            # stand-ins for remote storage. Preserve the original status so startup
            # recovery can attempt direct destination verification.
            $isBothLocal = [string]$jobOperation.Reason -match '(?i)both local'
            if (-not $isBothLocal) {
                $terminalStatuses = @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded')
                if ([string]$item['Status'] -notin $terminalStatuses) {
                    if ([string]::IsNullOrWhiteSpace([string]$item['StatusBeforeReconciliation'])) {
                        $item['StatusBeforeReconciliation'] = [string]$item['Status']
                    }
                    $item['Status'] = 'Needs reconciliation: operation unresolved'
                    $item['ReconciliationStatus'] = 'Required'
                    $item['LastError'] = [string]$jobOperation.Reason
                    $item['WorkerPid'] = 0
                    $item['WorkerLeaseUtc'] = $null
                    $item['JobId'] = ''
                }
            }
        }

        $loadedItems.Add($item)
        $loadedCount++
    }
    }

    $script:CloudTransferQueue.Clear()
    foreach ($loadedItem in $loadedItems) { [void]$script:CloudTransferQueue.Add($loadedItem) }

    # Settlement evidence is part of durable state; reload it with the jobs so a restart
    # cannot resurrect a preserved staged file that was already verified on the provider.
    $script:CloudTransferSettledStaged.Clear()
    $settledObj = Get-CloudTransferFieldValue $parsed 'SettledStagedRevisions'
    if ($settledObj) {
        foreach ($entry in @($settledObj)) {
            if ($null -eq $entry) { continue }
            $entryIdentity = [string](Get-CloudTransferFieldValue $entry 'Identity')
            $entryWrite = [string](Get-CloudTransferFieldValue $entry 'LastWriteUtc')
            if ([string]::IsNullOrEmpty($entryIdentity) -or [string]::IsNullOrWhiteSpace($entryWrite)) { continue }
            $entrySize = [int64](Get-CloudTransferFieldValue $entry 'Size')
            $script:CloudTransferSettledStaged[$entryIdentity] = @{
                Size         = $entrySize
                LastWriteUtc = $entryWrite
                ConfirmedUtc = [string](Get-CloudTransferFieldValue $entry 'ConfirmedUtc')
            }
        }
    }

    Set-TransferStateInitializedMarker -QueuePath $targetFile | Out-Null

    return $loadedCount
}

# ==============================================================================
# DURABLE FOLDER BATCH INGESTION & PIPELINE
# ==============================================================================

function Add-CloudTransferRemoteBatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object]$SourceAccount,
        [Parameter(Mandatory = $false)][AllowEmptyString()][string]$SourcePath = '',
        [Parameter(Mandatory = $true)][object]$DestinationAccount,
        [Parameter(Mandatory = $false)][AllowEmptyString()][string]$DestinationFolderPath = '',
        [Parameter(Mandatory = $false)][switch]$SourceIsDirectory,
        [ValidateSet('Overwrite', 'Skip', 'Rename')][string]$ConflictAction = 'Skip',
        [switch]$IsMove,
        [string]$BandwidthLimit = '',
        [hashtable]$ScanPlan,
        [switch]$OnlyScan
    )

    if ((Get-CloudTransferProviderId $SourceAccount) -eq 'local' -or
        (Get-CloudTransferProviderId $DestinationAccount) -eq 'local') {
        throw 'Remote cloud copy requires cloud accounts at both endpoints.'
    }

    if ($ScanPlan) {
        $cleanSourcePath = Normalize-CloudPath -Path $SourcePath
        $cleanDestinationRoot = Normalize-CloudPath -Path $DestinationFolderPath
        if ([string]$ScanPlan.SourceProvider -ne (Get-CloudTransferProviderId $SourceAccount) -or
            [string]$ScanPlan.SourceAccountId -ne [string](Get-CloudTransferFieldValue $SourceAccount 'Id') -or
            [string]$ScanPlan.DestinationProvider -ne (Get-CloudTransferProviderId $DestinationAccount) -or
            [string]$ScanPlan.DestinationAccountId -ne [string](Get-CloudTransferFieldValue $DestinationAccount 'Id') -or
            [string]$ScanPlan.SourcePath -ne $cleanSourcePath -or
            [string]$ScanPlan.DestinationFolderPath -ne $cleanDestinationRoot) {
            throw 'The remote scan plan does not match the selected cloud accounts and paths.'
        }
        $files = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($file in @($ScanPlan.Files)) { $files.Add([hashtable]$file) }
        $destinationInventory = $ScanPlan.DestinationInventory
    } else {
        $cleanSourcePath = Normalize-CloudPath -Path $SourcePath
        $cleanDestinationRoot = Normalize-CloudPath -Path $DestinationFolderPath
        $files = [System.Collections.Generic.List[hashtable]]::new()

    if ($SourceIsDirectory) {
        $pendingDirectories = [System.Collections.Generic.Queue[hashtable]]::new()
        $pendingDirectories.Enqueue(@{ Path = $cleanSourcePath; RelativePath = '' })
        $visitedDirectories = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

        while ($pendingDirectories.Count -gt 0) {
            $directory = $pendingDirectories.Dequeue()
            $directoryPath = [string]$directory['Path']
            if (-not $visitedDirectories.Add($directoryPath)) { continue }
            try {
                $children = @(Get-CloudDirectoryContents -Account $SourceAccount -Path $directoryPath -BypassLocalMount)
            } catch {
                throw "Could not scan cloud source folder '$directoryPath': $($_.Exception.Message)"
            }

            foreach ($child in $children) {
                $name = [string](Get-CloudTransferFieldValue $child 'Name')
                if ([string]::IsNullOrWhiteSpace($name) -or $name -in @('.', '..') -or $name.Contains('/') -or $name.Contains('\')) {
                    throw "Cloud source listing returned an unsafe item name in '$directoryPath'."
                }
                $isDirectory = [bool](Get-CloudTransferFieldValue $child 'IsDir')
                $childPath = if ($directoryPath) { Normalize-CloudPath "$directoryPath/$name" } else { Normalize-CloudPath $name }
                $relativePath = if ([string]$directory['RelativePath']) { Normalize-CloudPath "$($directory['RelativePath'])/$name" } else { $name }
                if ($isDirectory) {
                    $pendingDirectories.Enqueue(@{ Path = $childPath; RelativePath = $relativePath })
                    continue
                }

                $size = 0L
                if (-not [int64]::TryParse([string](Get-CloudTransferFieldValue $child 'Size'), [ref]$size) -or $size -lt 0L) {
                    throw "Cloud source listing returned an invalid file size for '$childPath'."
                }
                $files.Add(@{
                    SourcePath = $childPath
                    RelativePath = $relativePath
                    FileName = $name
                    SizeBytes = $size
                    LastWriteUtc = [string](Get-CloudTransferFieldValue $child 'ModTime')
                })
            }
        }
    } else {
        if ([string]::IsNullOrWhiteSpace($cleanSourcePath)) {
            throw 'Select a cloud file or folder before starting a cloud copy.'
        }
        $sourceParent = if ($cleanSourcePath.Contains('/')) { $cleanSourcePath.Substring(0, $cleanSourcePath.LastIndexOf('/')) } else { '' }
        $sourceName = if ($cleanSourcePath.Contains('/')) { $cleanSourcePath.Substring($cleanSourcePath.LastIndexOf('/') + 1) } else { $cleanSourcePath }
        $sourceChildren = @(Get-CloudDirectoryContents -Account $SourceAccount -Path $sourceParent -BypassLocalMount)
        $sourceFile = $null
        foreach ($child in $sourceChildren) {
            if ([string]::Equals([string](Get-CloudTransferFieldValue $child 'Name'), $sourceName, [System.StringComparison]::Ordinal)) {
                $sourceFile = $child
                break
            }
        }
        if ($null -eq $sourceFile -or [bool](Get-CloudTransferFieldValue $sourceFile 'IsDir')) {
            throw "Cloud source file '$cleanSourcePath' was not found."
        }
        $size = 0L
        if (-not [int64]::TryParse([string](Get-CloudTransferFieldValue $sourceFile 'Size'), [ref]$size) -or $size -lt 0L) {
            throw "Cloud source listing returned an invalid file size for '$cleanSourcePath'."
        }
        $files.Add(@{
            SourcePath = $cleanSourcePath
            RelativePath = $sourceName
            FileName = $sourceName
            SizeBytes = $size
            LastWriteUtc = [string](Get-CloudTransferFieldValue $sourceFile 'ModTime')
        })
    }

    $destinationFolders = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($file in $files) {
        $destinationFilePath = if ($cleanDestinationRoot) {
            Normalize-CloudPath "$cleanDestinationRoot/$($file['RelativePath'])"
        } else {
            Normalize-CloudPath ([string]$file['RelativePath'])
        }
        $destinationParent = if ($destinationFilePath.Contains('/')) { $destinationFilePath.Substring(0, $destinationFilePath.LastIndexOf('/')) } else { '' }
        [void]$destinationFolders.Add($destinationParent)
        $file['DestinationFilePath'] = $destinationFilePath
        $file['DestinationFolderPath'] = $destinationParent
    }

    $destinationInventory = $null
    if ($ConflictAction -eq 'Skip' -and $files.Count -gt 0 -and (Get-Command Get-RemoteFileInventoryMap -ErrorAction SilentlyContinue)) {
        $destinationInventory = Get-RemoteFileInventoryMap `
            -DestinationAccount $DestinationAccount `
            -DestinationFolderPaths @($destinationFolders) `
            -BypassLedger
    }
    }

    $batchId = 'cloudcopy_' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
    $batchName = if ($cleanSourcePath) { "Cloud copy: $cleanSourcePath" } else { 'Cloud copy: account root' }
    $scanResult = @{
        SourceProvider = Get-CloudTransferProviderId $SourceAccount
        SourceAccountId = [string](Get-CloudTransferFieldValue $SourceAccount 'Id')
        SourcePath = $cleanSourcePath
        DestinationProvider = Get-CloudTransferProviderId $DestinationAccount
        DestinationAccountId = [string](Get-CloudTransferFieldValue $DestinationAccount 'Id')
        DestinationFolderPath = $cleanDestinationRoot
        Files = $files.ToArray()
        DestinationInventory = $destinationInventory
    }
    if ($OnlyScan) { return $scanResult }

    $queuedJobs = [System.Collections.Generic.List[object]]::new()
    $alreadyQueuedJobs = [System.Collections.Generic.List[object]]::new()
    $skippedPaths = [System.Collections.Generic.List[string]]::new()
    $alreadyPresentCount = 0
    $alreadyPresentBytes = 0L
    $sameLocationCount = 0
    foreach ($file in $files) {
        $sourceFilePath = [string]$file['SourcePath']
        $destinationFilePath = [string]$file['DestinationFilePath']
        $isSameObject = Test-CloudTransferSameRemoteObject `
            -SourceAccount $SourceAccount `
            -SourcePath $sourceFilePath `
            -DestinationAccount $DestinationAccount `
            -DestinationFilePath $destinationFilePath
        if ($isSameObject) {
            $sameLocationCount++
            $alreadyPresentCount++
            $alreadyPresentBytes += [int64]$file['SizeBytes']
            $skippedPaths.Add($sourceFilePath)
            continue
        }

        if ($ConflictAction -eq 'Skip' -and $destinationInventory -and $destinationInventory.ContainsKey($destinationFilePath)) {
            $candidate = $destinationInventory[$destinationFilePath]
            if (-not [bool]$candidate['IsDirectory'] -and [int64]$candidate['SizeBytes'] -eq [int64]$file['SizeBytes']) {
                $alreadyPresentCount++
                $alreadyPresentBytes += [int64]$file['SizeBytes']
                $skippedPaths.Add($sourceFilePath)
                continue
            }
        }

        $job = Add-CloudTransferQueueItem `
            -SourceAccount $SourceAccount `
            -SourcePath $sourceFilePath `
            -DestinationAccount $DestinationAccount `
            -DestinationPath ([string]$file['DestinationFolderPath']) `
            -ConflictAction $ConflictAction `
            -IsMove:$IsMove `
            -FileSizeBytes ([int64]$file['SizeBytes']) `
            -BandwidthLimit $BandwidthLimit `
            -BatchId $batchId `
            -BatchName $batchName `
            -RelativePath ([string]$file['RelativePath']) `
            -SourceLastWriteUtc ([string]$file['LastWriteUtc']) `
            -OperationType 'CloudCopy' `
            -Origin 'CloudCopyUI' `
            -AllowNewAttempt `
            -SkipPersist
        if ($null -ne $job) { $queuedJobs.Add($job) }
        else {
            $transferKey = Get-CloudTransferLogicalKey `
                -OperationType 'CloudCopy' `
                -SourceProvider (Get-CloudTransferProviderId $SourceAccount) `
                -SourceAccountId ([string](Get-CloudTransferFieldValue $SourceAccount 'Id')) `
                -SourcePath $sourceFilePath `
                -DestinationProvider (Get-CloudTransferProviderId $DestinationAccount) `
                -DestinationAccountId ([string](Get-CloudTransferFieldValue $DestinationAccount 'Id')) `
                -DestinationFilePath $destinationFilePath `
                -FileSizeBytes ([int64]$file['SizeBytes']) `
                -SourceLastWriteUtc ([string]$file['LastWriteUtc'])
            $terminalDuplicate = $null
            $foundActiveDuplicate = $false
            foreach ($existingJob in @($script:CloudTransferQueue)) {
                if ([string]::Equals([string](Get-CloudTransferFieldValue $existingJob 'TransferKey'), $transferKey, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $existingStatus = [string](Get-CloudTransferFieldValue $existingJob 'Status')
                    $isTerminalDuplicate = $existingStatus -in @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded') -or $existingStatus -like 'Needs attention*'
                    if ($isTerminalDuplicate) {
                        if ($null -eq $terminalDuplicate) { $terminalDuplicate = $existingJob }
                        continue
                    }
                    $alreadyQueuedJobs.Add($existingJob)
                    $foundActiveDuplicate = $true
                    break
                }
            }
            if ($terminalDuplicate -and -not $foundActiveDuplicate) { $alreadyQueuedJobs.Add($terminalDuplicate) }
        }
    }

    if ($queuedJobs.Count -gt 0) { Save-DurableTransferQueue | Out-Null }
    return [ordered]@{
        BatchId = if ($queuedJobs.Count -gt 0) { $batchId } else { '' }
        BatchName = $batchName
        TotalFiles = $files.Count
        QueuedCount = $queuedJobs.Count
        AlreadyQueuedCount = $alreadyQueuedJobs.Count
        AlreadyPresentCount = $alreadyPresentCount
        AlreadyPresentBytes = $alreadyPresentBytes
        SameLocationCount = $sameLocationCount
        SkippedPaths = $skippedPaths.ToArray()
        Jobs = $queuedJobs.ToArray()
        ExistingJobs = $alreadyQueuedJobs.ToArray()
    }
}

function Add-CloudTransferFolderBatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$SourceAccount,

        [Parameter(Mandatory = $true)]
        [string]$SourceFolderPath,

        [Parameter(Mandatory = $true)]
        [object]$DestinationAccount,

        [Parameter(Mandatory = $false)]
        [string]$DestinationFolderPath = '',

        [ValidateSet('Overwrite', 'Skip', 'Rename')]
        [string]$ConflictAction = 'Skip',

        [switch]$IsMove,

        [string]$BandwidthLimit = ''
    )

    if ([string]::IsNullOrWhiteSpace($SourceFolderPath)) {
        throw "SourceFolderPath cannot be empty."
    }

    if (-not (Test-Path -LiteralPath $SourceFolderPath -PathType Container)) {
        throw "Source folder does not exist or is not a directory: $SourceFolderPath"
    }

    $cleanSourceRoot = $SourceFolderPath.TrimEnd('\', '/')
    $folderItem = Get-Item -LiteralPath $cleanSourceRoot -ErrorAction Stop
    $batchName = if ($folderItem -and $folderItem.Name) { $folderItem.Name } else { [System.IO.Path]::GetFileName($cleanSourceRoot) }
    if (-not $batchName) { $batchName = 'FolderBatch' }

    $batchId = "batch_" + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $rootLen = $cleanSourceRoot.Length

    $srcAccId = [string](Get-CloudTransferFieldValue $SourceAccount 'Id')
    $srcProvId = Get-CloudTransferProviderId $SourceAccount
    if ([string]::IsNullOrWhiteSpace($srcProvId)) { $srcProvId = 'local' }
    $dstAccId = [string](Get-CloudTransferFieldValue $DestinationAccount 'Id')
    $dstProvId = Get-CloudTransferProviderId $DestinationAccount
    if ([string]::IsNullOrWhiteSpace($dstProvId)) { $dstProvId = 'gdrive' }

    # Streaming recursive enumeration using [System.IO.Directory]::EnumerateFiles
    # Avoids loading entire tree into memory for folders with thousands of files
    $filesEnumerate = [System.IO.Directory]::EnumerateFiles($cleanSourceRoot, '*', [System.IO.SearchOption]::AllDirectories)
    $createdJobs = [System.Collections.Generic.List[hashtable]]::new()
    $knownTransferKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($existingJob in @($script:CloudTransferQueue)) {
        $tk = [string](Get-CloudTransferFieldValue $existingJob 'TransferKey')
        if ($tk) {
            $knownTransferKeys.Add($tk) | Out-Null
        }
    }
    $totalBatchBytes = 0L
    $totalFilesScanned = 0
    $alreadyTrackedCount = 0
    $alreadyPresentCount = 0
    $alreadyPresentBytes = 0L

    $targetRemoteFolders = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $baseRemoteFolder = if ($DestinationFolderPath) { Normalize-CloudPath -Path $DestinationFolderPath } else { '' }
    [void]$targetRemoteFolders.Add($baseRemoteFolder)
    foreach ($sourceDirectory in [System.IO.Directory]::EnumerateDirectories($cleanSourceRoot, '*', [System.IO.SearchOption]::AllDirectories)) {
        $relativeDirectory = $sourceDirectory.Substring($rootLen).TrimStart('\', '/').Replace('\', '/')
        $targetFolder = if ($baseRemoteFolder) { Normalize-CloudPath -Path "$baseRemoteFolder/$relativeDirectory" } else { Normalize-CloudPath -Path $relativeDirectory }
        [void]$targetRemoteFolders.Add($targetFolder)
    }
    $remoteInventory = Get-RemoteFileInventoryMap -DestinationAccount $DestinationAccount -DestinationFolderPaths @($targetRemoteFolders) -BypassLedger

    foreach ($filePath in $filesEnumerate) {
        $fi = [System.IO.FileInfo]::new($filePath)
        $fileSize = [int64]$fi.Length
        $totalBatchBytes += $fileSize
        $totalFilesScanned++
        $fileName = $fi.Name

        # Compute relative subfolder path (e.g. "subA/file.txt")
        $relPath = $filePath.Substring($rootLen).TrimStart('\', '/').Replace('\', '/')

        # Compute clean destination file path (preserves folder hierarchy)
        $cleanDest = if ($DestinationFolderPath) {
            Normalize-CloudPath -Path "$DestinationFolderPath/$relPath"
        } else {
            Normalize-CloudPath -Path $relPath
        }

        # Compute destination parent directory for rclone copy
        $destDir = if ($cleanDest.Contains('/')) {
            $cleanDest.Substring(0, $cleanDest.LastIndexOf('/'))
        } else {
            ''
        }

        $sourceLastWriteUtc = $fi.LastWriteTimeUtc.ToString('o')
        $transferKey = Get-CloudTransferLogicalKey `
            -OperationType 'Upload' `
            -SourceProvider 'local' `
            -SourceAccountId $srcAccId `
            -SourcePath $filePath `
            -DestinationProvider $dstProvId `
            -DestinationAccountId $dstAccId `
            -DestinationFilePath $cleanDest `
            -FileSizeBytes $fileSize `
            -SourceLastWriteUtc $sourceLastWriteUtc
        if (-not $knownTransferKeys.Add($transferKey)) {
            $alreadyTrackedCount++
            continue
        }

        $jobId = "job_$transferKey"

        # Rapid deduplication & format check against cloud storage
        $dedupStatus = 'New'
        $isAlreadyInCloud = $false
        if ($ConflictAction -eq 'Skip') {
            if ($null -ne $remoteInventory -and (Get-Command Classify-TransferCandidate -ErrorAction SilentlyContinue)) {
                $classification = Classify-TransferCandidate `
                    -LocalFilePath $filePath `
                    -DestinationRelativePath $cleanDest `
                    -RemoteInventoryMap $remoteInventory `
                    -DestinationAccount $DestinationAccount
                $dedupStatus = [string]$classification.Status
                if ($dedupStatus -eq 'AlreadyInCloud') {
                    $isAlreadyInCloud = $true
                    $alreadyPresentCount++
                    $alreadyPresentBytes += $fileSize
                }
            } elseif (Get-Command Test-RemoteCloudFileDeduplication -ErrorAction SilentlyContinue) {
                $dedupDirect = Test-RemoteCloudFileDeduplication `
                    -AccountId $dstAccId `
                    -ProviderId $dstProvId `
                    -RemotePath $cleanDest `
                    -LocalSizeBytes $fileSize `
                    -LocalFilePath $filePath `
                    -Account $DestinationAccount `
                    -RequireLiveCheck
                if ($dedupDirect.IsPresent) {
                    $isAlreadyInCloud = $true
                    $alreadyPresentCount++
                    $alreadyPresentBytes += $fileSize
                }
            }
        }

        if ($isAlreadyInCloud) {
            $jobItem = [hashtable]::Synchronized(@{
                JobId = $jobId
                QueueId = $jobId
                TransferKey = $transferKey
                SourceLastWriteUtc = $sourceLastWriteUtc
                BatchId = $batchId
                BatchName = $batchName
                AccountId = $dstAccId
                ProviderId = $dstProvId
                SourceAccount = $SourceAccount
                DestinationAccount = $DestinationAccount
                SourcePath = $filePath
                DestinationPath = $destDir
                DestinationFilePath = $cleanDest
                DestinationDirectory = $destDir
                RelativePath = $relPath
                ConflictAction = $ConflictAction
                IsMove = [bool]$IsMove
                Status = 'Completed and remotely confirmed'
                RetryCount = 0
                VerificationRetryCount = 0
                MaxRetries = 3
                NextRetryUtc = [DateTime]::MinValue
                EnqueuedUtc = [DateTime]::UtcNow
                StartedUtc = [DateTime]::UtcNow
                CompletedUtc = [DateTime]::UtcNow
                LastProgressUtc = [DateTime]::UtcNow
                WorkerPid = 0
                WorkerLeaseUtc = $null
                LastError = 'Skipped: file already present in cloud with identical format and size.'
                FileName = $fileName
                FileSizeBytes = $fileSize
                BytesTransferred = $fileSize
                Percentage = 100.0
                SmoothedSpeed = 0.0
                EtaSeconds = 0
                BandwidthLimit = $BandwidthLimit
                RemoteHash = ''
                VerificationType = 'PreTransferDeduplication'
                DeduplicationStatus = 'AlreadyInCloud'
            })
            Record-CloudDedupVerifiedFile -AccountId $dstAccId -ProviderId $dstProvId -RemotePath $cleanDest -SizeBytes $fileSize -SkipPersist
        } else {
            $jobItem = [hashtable]::Synchronized(@{
                JobId = $jobId
                QueueId = $jobId
                TransferKey = $transferKey
                SourceLastWriteUtc = $sourceLastWriteUtc
                BatchId = $batchId
                BatchName = $batchName
                AccountId = $dstAccId
                ProviderId = $dstProvId
                SourceAccount = $SourceAccount
                DestinationAccount = $DestinationAccount
                SourcePath = $filePath
                DestinationPath = $destDir
                DestinationFilePath = $cleanDest
                DestinationDirectory = $destDir
                RelativePath = $relPath
                ConflictAction = $ConflictAction
                IsMove = [bool]$IsMove
                Status = 'Queued'
                RetryCount = 0
                VerificationRetryCount = 0
                MaxRetries = 3
                NextRetryUtc = [DateTime]::MinValue
                EnqueuedUtc = [DateTime]::UtcNow
                StartedUtc = $null
                CompletedUtc = $null
                LastProgressUtc = $null
                WorkerPid = 0
                WorkerLeaseUtc = $null
                LastError = ''
                FileName = $fileName
                FileSizeBytes = $fileSize
                BytesTransferred = 0L
                Percentage = 0.0
                SmoothedSpeed = 0.0
                EtaSeconds = $null
                BandwidthLimit = $BandwidthLimit
                RemoteHash = ''
                VerificationType = ''
                DeduplicationStatus = $dedupStatus
            })
        }

        [void]$script:CloudTransferQueue.Add($jobItem)
        $createdJobs.Add($jobItem)
    }

    try { Save-CloudDedupLedger } catch { }

    # Persist the complete batch before returning confirmation. If persistence fails,
    # remove only the new in-memory records; the local source files remain untouched.
    try {
        Save-DurableTransferQueue | Out-Null
    } catch {
        foreach ($created in $createdJobs) { [void]$script:CloudTransferQueue.Remove($created) }
        throw
    }

    return [ordered]@{
        BatchId = $batchId
        BatchName = $batchName
        TotalFiles = $totalFilesScanned
        NewlyQueuedFiles = $createdJobs.Count
        AlreadyTrackedFiles = $alreadyTrackedCount
        AlreadyPresentInCloudCount = $alreadyPresentCount
        SkippedBytes = $alreadyPresentBytes
        TotalBytes = $totalBatchBytes
        Jobs = $createdJobs.ToArray()
    }
}

function Set-CloudTransferStagedCacheCleanupLink {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Job,
        [object[]]$Candidates = @(),
        [string]$DestinationAccountId = '',
        [string]$DestinationProviderId = '',
        [string]$DestinationRelativePath = '',
        [int64]$ExpectedSizeBytes = -1L,
        [string]$ExpectedSha256 = ''
    )

    if ($Job.Contains('RecoveredFromVfsCache') -and [bool]$Job['RecoveredFromVfsCache']) { return $false }
    $expectedAccountKey = Get-CloudTransferAccountKey -AccountId $DestinationAccountId -ProviderId $DestinationProviderId
    $expectedRelative = Normalize-CloudPath -Path $DestinationRelativePath
    $pathComparison = if ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }
    $candidateMatches = [System.Collections.Generic.List[object]]::new()

    foreach ($candidate in @($Candidates)) {
        if ($null -eq $candidate -or -not [bool](Get-CloudTransferFieldValue $candidate 'IsOutsideActiveCache')) { continue }
        $candidateState = [string](Get-CloudTransferFieldValue $candidate 'State')
        $ambiguousReview = $candidateState -match '^Needs review' -and $candidateState -notmatch 'outside the active rclone cache root'
        if ([bool](Get-CloudTransferFieldValue $candidate 'HasStagedPathConflict') -or $ambiguousReview) { continue }
        $candidateProvider = ([string](Get-CloudTransferFieldValue $candidate 'ProviderId')).ToLowerInvariant()
        $candidateAccountKey = Get-CloudTransferAccountKey `
            -AccountId ([string](Get-CloudTransferFieldValue $candidate 'AccountId')) `
            -ProviderId $candidateProvider
        $candidateRelative = Normalize-CloudPath -Path ([string](Get-CloudTransferFieldValue $candidate 'RelativePath'))
        if (-not $expectedAccountKey -or $candidateAccountKey -ne $expectedAccountKey -or
            $candidateProvider -ne ([string]$DestinationProviderId).ToLowerInvariant() -or
            -not [string]::Equals($candidateRelative, $expectedRelative, $pathComparison)) { continue }

        $candidatePath = [string](Get-CloudTransferFieldValue $candidate 'Path')
        if (-not $candidatePath -or -not (Test-Path -LiteralPath $candidatePath -PathType Leaf)) { continue }
        try {
            if (Get-Command Test-CloudTransferPathContainsReparsePoint -ErrorAction SilentlyContinue) {
                if (Test-CloudTransferPathContainsReparsePoint -Path $candidatePath) { continue }
            }
            $candidateInfo = Get-Item -LiteralPath $candidatePath -Force -ErrorAction Stop
            $candidateSize = [int64](Get-CloudTransferFieldValue $candidate 'Length' -1L)
            $candidateWrite = Get-CloudTransferFieldValue $candidate 'LastWriteTimeUtc' $null
            $candidateWriteUtc = [DateTime]::MinValue
            if ($candidateWrite -is [DateTime]) {
                $candidateWriteUtc = ([DateTime]$candidateWrite).ToUniversalTime()
            } elseif (-not [DateTime]::TryParse([string]$candidateWrite, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$candidateWriteUtc)) {
                continue
            }
            if ($candidateInfo.Length -ne $ExpectedSizeBytes -or $candidateSize -ne $ExpectedSizeBytes -or
                $candidateInfo.LastWriteTimeUtc.Ticks -ne $candidateWriteUtc.Ticks) { continue }
            $candidateMatches.Add([pscustomobject]@{ Path = $candidatePath; LastWriteUtc = $candidateInfo.LastWriteTimeUtc.ToString('o') })
        } catch { }
    }

    if ($candidateMatches.Count -ne 1 -or $ExpectedSha256 -notmatch '^[A-Fa-f0-9]{64}$') { return $false }
    $Job['RecoveredFromVfsCache'] = $true
    $Job['StagedSourcePath'] = [string]$candidateMatches[0].Path
    $Job['StagedSourceLastWriteUtc'] = [string]$candidateMatches[0].LastWriteUtc
    $Job['StagedSourceSha256'] = $ExpectedSha256.ToLowerInvariant()
    $Job['StagedCleanupStatus'] = 'Pending'
    return $true
}

function Get-CloudTransferStagedCacheLinkPlans {
    [CmdletBinding()]
    param([object[]]$Jobs = @(), [object[]]$Candidates = @())

    $plans = [System.Collections.Generic.List[object]]::new()
    $isUnix = ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix)
    $pathComparison = if ($isUnix) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }
    $pathComparer = if ($isUnix) { [System.StringComparer]::Ordinal } else { [System.StringComparer]::OrdinalIgnoreCase }
    $usedPaths = [System.Collections.Generic.HashSet[string]]::new($pathComparer)

    foreach ($job in @($Jobs)) {
        if ($null -eq $job -or [bool](Get-CloudTransferFieldValue $job 'RecoveredFromVfsCache')) { continue }
        if ([string](Get-CloudTransferFieldValue $job 'Origin') -ne 'UserDrop' -or
            [string](Get-CloudTransferFieldValue $job 'OperationType') -ne 'Upload') { continue }
        if ([string](Get-CloudTransferFieldValue $job 'Status') -notin @(
            'Queued', 'Uploading', 'Staging', 'Waiting for network/provider',
            'Upload pending remote confirmation', 'Awaiting remote confirmation',
            'Verifying remote file', 'Completed and remotely confirmed')) { continue }

        $sourcePath = [string](Get-CloudTransferFieldValue $job 'SourcePath')
        $sourceWriteRaw = [string](Get-CloudTransferFieldValue $job 'SourceLastWriteUtc')
        $expectedSize = [int64](Get-CloudTransferFieldValue $job 'FileSizeBytes' -1L)
        $providerId = ([string](Get-CloudTransferFieldValue $job 'DestinationProvider')).ToLowerInvariant()
        $accountId = [string](Get-CloudTransferFieldValue $job 'DestinationAccountId')
        $relativePath = Normalize-CloudPath -Path ([string](Get-CloudTransferFieldValue $job 'DestinationFilePath'))
        if (-not $sourcePath -or $expectedSize -lt 0 -or -not $providerId -or -not $accountId -or -not $relativePath) { continue }

        try {
            if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf) -or
                (Get-Command Test-CloudTransferPathContainsReparsePoint -ErrorAction SilentlyContinue) -and
                (Test-CloudTransferPathContainsReparsePoint -Path $sourcePath)) { continue }
            $sourceInfo = Get-Item -LiteralPath $sourcePath -Force -ErrorAction Stop
            $expectedSourceWrite = [DateTime]::MinValue
            if ($sourceInfo.Length -ne $expectedSize -or
                -not [DateTime]::TryParse($sourceWriteRaw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$expectedSourceWrite)) { continue }
            if ($expectedSourceWrite.Kind -ne [DateTimeKind]::Utc) { $expectedSourceWrite = $expectedSourceWrite.ToUniversalTime() }
            if ($sourceInfo.LastWriteTimeUtc.Ticks -ne $expectedSourceWrite.Ticks) { continue }
        } catch { continue }

        $accountKey = Get-CloudTransferAccountKey -AccountId $accountId -ProviderId $providerId
        $matchingCandidates = [System.Collections.Generic.List[object]]::new()
        foreach ($candidate in @($Candidates)) {
            if ($null -eq $candidate -or -not [bool](Get-CloudTransferFieldValue $candidate 'IsOutsideActiveCache')) { continue }
            if ([bool](Get-CloudTransferFieldValue $candidate 'HasStagedPathConflict')) { continue }
            $candidateState = [string](Get-CloudTransferFieldValue $candidate 'State')
            if ($candidateState -match '^Needs review' -and $candidateState -notmatch 'outside the active rclone cache root') { continue }
            $candidateProvider = ([string](Get-CloudTransferFieldValue $candidate 'ProviderId')).ToLowerInvariant()
            $candidateAccountKey = Get-CloudTransferAccountKey `
                -AccountId ([string](Get-CloudTransferFieldValue $candidate 'AccountId')) `
                -ProviderId $candidateProvider
            $candidateRelative = Normalize-CloudPath -Path ([string](Get-CloudTransferFieldValue $candidate 'RelativePath'))
            if ($candidateProvider -ne $providerId -or $candidateAccountKey -ne $accountKey -or
                -not [string]::Equals($candidateRelative, $relativePath, $pathComparison)) { continue }
            $candidatePath = [string](Get-CloudTransferFieldValue $candidate 'Path')
            if (-not $candidatePath -or $usedPaths.Contains($candidatePath) -or -not (Test-Path -LiteralPath $candidatePath -PathType Leaf)) { continue }
            try {
                if (Get-Command Test-CloudTransferPathContainsReparsePoint -ErrorAction SilentlyContinue) {
                    if (Test-CloudTransferPathContainsReparsePoint -Path $candidatePath) { continue }
                }
                $candidateInfo = Get-Item -LiteralPath $candidatePath -Force -ErrorAction Stop
                $candidateSize = [int64](Get-CloudTransferFieldValue $candidate 'Length' -1L)
                $candidateWrite = Get-CloudTransferFieldValue $candidate 'LastWriteTimeUtc' $null
                $candidateWriteUtc = [DateTime]::MinValue
                if ($candidateInfo.Length -ne $expectedSize -or $candidateSize -ne $expectedSize -or
                    -not ($candidateWrite -is [DateTime])) { continue }
                $candidateWriteUtc = ([DateTime]$candidateWrite).ToUniversalTime()
                if ($candidateInfo.LastWriteTimeUtc.Ticks -ne $candidateWriteUtc.Ticks) { continue }
                $matchingCandidates.Add([pscustomobject]@{ Item = $candidate; Path = $candidatePath; WriteUtc = $candidateWriteUtc })
            } catch { }
        }
        if ($matchingCandidates.Count -ne 1) { continue }

        $match = $matchingCandidates[0]
        $sourceStream = $null
        $stagedStream = $null
        try {
            # This worker hashes only candidates that already match an explicit job
            # by provider/account, cloud path, and size; no whole-cache hashing occurs.
            $sourceStream = [System.IO.File]::Open($sourcePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
            $stagedStream = [System.IO.File]::Open([string]$match.Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
            if ($sourceStream.Length -ne $expectedSize -or $stagedStream.Length -ne $expectedSize) { continue }
            $sourceHash = Get-CacheStreamSha256 -Stream $sourceStream
            $stagedHash = Get-CacheStreamSha256 -Stream $stagedStream
            $sourceInfoAfter = Get-Item -LiteralPath $sourcePath -Force -ErrorAction Stop
            $stagedInfoAfter = Get-Item -LiteralPath ([string]$match.Path) -Force -ErrorAction Stop
            if ($sourceHash -ne $stagedHash -or $sourceInfoAfter.Length -ne $expectedSize -or
                $sourceInfoAfter.LastWriteTimeUtc.Ticks -ne $expectedSourceWrite.Ticks -or
                $stagedInfoAfter.Length -ne $expectedSize -or
                $stagedInfoAfter.LastWriteTimeUtc.Ticks -ne $match.WriteUtc.Ticks) { continue }

            $plans.Add([pscustomobject]@{
                QueueId = [string](Get-CloudTransferFieldValue $job 'QueueId')
                CandidatePath = [string]$match.Path
                Candidate = $match.Item
                DestinationAccountId = $accountId
                DestinationProvider = $providerId
                DestinationRelativePath = $relativePath
                ExpectedSizeBytes = $expectedSize
                ExpectedSha256 = $sourceHash
            })
            [void]$usedPaths.Add([string]$match.Path)
        } catch {
            continue
        } finally {
            if ($sourceStream) { $sourceStream.Dispose() }
            if ($stagedStream) { $stagedStream.Dispose() }
        }
    }

    return @($plans.ToArray())
}

function Add-CloudTransferDroppedItems {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$DestinationAccount,

        [Parameter(Mandatory = $true)]
        [string[]]$DroppedPaths,

        [Parameter(Mandatory = $false)]
        [string]$DestinationFolderPath = '',

        [ValidateSet('Overwrite', 'Skip', 'Rename')]
        [string]$ConflictAction = 'Skip',

        [Parameter(Mandatory = $false)]
        [string]$BatchName = '',

        # UI callers can persist explicit user selections immediately and let the
        # background queue perform remote deduplication, avoiding a provider scan
        # on the dispatcher thread.
        [switch]$DeferRemotePreflight,

        [Parameter(Mandatory = $false)]
        [string]$BandwidthLimit = ''
    )

    if (-not $DroppedPaths -or $DroppedPaths.Count -eq 0) {
        return [ordered]@{
            TotalDropped   = 0
            SkippedCount   = 0
            SkippedBytes   = 0L
            QueuedCount    = 0
            NewlyQueuedCount = 0
            AlreadyTrackedCount = 0
            AlreadyTrackedBytes = 0L
            QueuedBytes    = 0L
            BatchId        = ''
            BatchName      = ''
            SkippedFiles   = @()
            QueuedJobs     = @()
        }
    }

    $localSourceAccount = @{
        Id = 'local'
        ProviderId = 'local'
        Email = 'local'
    }

    $dstAccId = [string](Get-CloudTransferFieldValue $DestinationAccount 'Id')
    $dstProvId = Get-CloudTransferProviderId $DestinationAccount
    if (-not $dstProvId) { $dstProvId = 'gdrive' }

    $batchId = "drop_" + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $bName = if ($BatchName) { $BatchName } else { "Drop_$(Get-Date -Format 'yyyyMMdd_HHmmss')" }

    # Expand any dropped directories recursively into individual files
    $expandedItems = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($dropPath in $DroppedPaths) {
        if ([string]::IsNullOrWhiteSpace($dropPath)) { continue }
        if (-not (Test-Path -LiteralPath $dropPath)) { continue }

        if (Test-Path -LiteralPath $dropPath -PathType Container) {
            $containerDir = $dropPath.TrimEnd('\', '/')
            $containerName = [System.IO.Path]::GetFileName($containerDir)
            $containerLen = $containerDir.Length
            $enumOptions = [System.IO.SearchOption]::AllDirectories
            $innerFiles = [System.IO.Directory]::EnumerateFiles($containerDir, '*', $enumOptions)
            foreach ($inf in $innerFiles) {
                $subRel = $inf.Substring($containerLen).TrimStart('\', '/').Replace('\', '/')
                $fullRel = if ($containerName) { "$containerName/$subRel" } else { $subRel }
                $expandedItems.Add(@{
                    FilePath     = $inf
                    RelativePath = $fullRel
                })
            }
        } elseif (Test-Path -LiteralPath $dropPath -PathType Leaf) {
            $fName = [System.IO.Path]::GetFileName($dropPath)
            $expandedItems.Add(@{
                FilePath     = $dropPath
                RelativePath = $fName
            })
        }
    }

    if ($expandedItems.Count -eq 0) {
        return [ordered]@{
            TotalDropped   = 0
            SkippedCount   = 0
            SkippedBytes   = 0L
            QueuedCount    = 0
            NewlyQueuedCount = 0
            AlreadyTrackedCount = 0
            AlreadyTrackedBytes = 0L
            QueuedBytes    = 0L
            BatchId        = $batchId
            BatchName      = $bName
            SkippedFiles   = @()
            QueuedJobs     = @()
        }
    }

    # Retrieve live inventories only for destination parents used by this drop.
    $targetRemoteFolders = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($item in $expandedItems) {
        $relative = [string]$item['RelativePath']
        $destinationPath = if ($DestinationFolderPath) {
            $cleanDestinationFolder = Normalize-CloudPath -Path $DestinationFolderPath
            Normalize-CloudPath -Path "$cleanDestinationFolder/$relative"
        } else {
            Normalize-CloudPath -Path $relative
        }
        $targetParent = if ($destinationPath.Contains('/')) { $destinationPath.Substring(0, $destinationPath.LastIndexOf('/')) } else { '' }
        [void]$targetRemoteFolders.Add($targetParent)
    }
    $remoteInventory = if ($DeferRemotePreflight) {
        [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::Ordinal)
    } else {
        Get-RemoteFileInventoryMap -DestinationAccount $DestinationAccount -DestinationFolderPaths @($targetRemoteFolders) -BypassLedger
    }

    $skippedFiles = [System.Collections.Generic.List[hashtable]]::new()
    $queuedJobs = [System.Collections.Generic.List[hashtable]]::new()
    $skippedBytes = 0L
    $queuedBytes = 0L
    $alreadyTrackedCount = 0
    $alreadyTrackedBytes = 0L

    foreach ($item in $expandedItems) {
        $fp = [string]$item['FilePath']
        $rel = [string]$item['RelativePath']
        $fi = [System.IO.FileInfo]::new($fp)
        $fSize = [int64]$fi.Length

        # Destination relative path in the cloud
        $destRel = if ($DestinationFolderPath) {
            $cleanDestDir = $DestinationFolderPath.Trim().Replace('\', '/').TrimStart('/').TrimEnd('/')
            "$cleanDestDir/$rel"
        } else {
            $rel
        }
        $destRel = Normalize-CloudPath -Path $destRel
        $destParentDir = if ($destRel.Contains('/')) { $destRel.Substring(0, $destRel.LastIndexOf('/')) } else { '' }

        # Check deduplication: Name, File Location, and exact File Size / Format
        $classification = if ($DeferRemotePreflight) {
            [ordered]@{
                Status = 'PreflightPending'
                Reason = 'Remote inventory will be checked by the background transfer scheduler.'
                LocalFormat = [string](Get-FileFormatCategory ([System.IO.Path]::GetExtension($fp)))
            }
        } else {
            Classify-TransferCandidate `
                -LocalFilePath $fp `
                -DestinationRelativePath $destRel `
                -RemoteInventoryMap $remoteInventory `
                -DestinationAccount $DestinationAccount
        }

        $isAlreadyInCloud = ($classification.Status -eq 'AlreadyInCloud')
        $dedupReason = [string]$classification.Reason
        $dedupFormat = [string]$classification.LocalFormat

        if ($isAlreadyInCloud) {
            # File is ALREADY present in the cloud with matching name, location, and exact size/format!
            # LEAVE that file without transferring again!
            $skippedBytes += $fSize
            $skippedFiles.Add([ordered]@{
                FilePath     = $fp
                RelativePath = $destRel
                SizeBytes    = $fSize
                Status       = 'AlreadyInCloud'
                Reason       = $dedupReason
            })

            # Ensure durable ledger records verification
            Record-CloudDedupVerifiedFile `
                -AccountId $dstAccId `
                -ProviderId $dstProvId `
                -RemotePath $destRel `
                -SizeBytes $fSize `
                -Format $dedupFormat `
                -SkipPersist
        } else {
            # File is either:
            # 1) New (not present in cloud),
            # 2) FormatMismatch (e.g. local is PNG but cloud had JPG),
            # 3) SizeMismatch (file was modified).
            # These files MUST be transferred!
            $queuedBytes += $fSize
            $job = Add-CloudTransferQueueItem `
                -SourceAccount $localSourceAccount `
                -SourcePath $fp `
                -DestinationAccount $DestinationAccount `
                -DestinationPath $destParentDir `
                -ConflictAction $ConflictAction `
                -MaxRetries 3 `
                -FileSizeBytes $fSize `
                -BatchId $batchId `
                -BatchName $bName `
                -RelativePath $rel `
                -OperationType 'Upload' `
                -Origin 'UserDrop' `
                -BandwidthLimit $BandwidthLimit `
                -AllowNewAttempt `
                -SkipPersist

            if ($null -ne $job) {
                $job['DeduplicationStatus'] = [string]$classification.Status
                $queuedJobs.Add($job)
            } else {
                $sourceRevision = $fi.LastWriteTimeUtc.ToString('o')
                $expectedTransferKey = Get-CloudTransferLogicalKey `
                    -OperationType 'Upload' `
                    -SourceProvider 'local' `
                    -SourceAccountId 'local' `
                    -SourcePath $fp `
                    -DestinationProvider $dstProvId `
                    -DestinationAccountId $dstAccId `
                    -DestinationFilePath $destRel `
                    -FileSizeBytes $fSize `
                    -SourceLastWriteUtc $sourceRevision
                $existingActive = $null
                foreach ($existingJob in @($script:CloudTransferQueue)) {
                    $existingKey = [string](Get-CloudTransferFieldValue $existingJob 'TransferKey')
                    $existingStatus = [string](Get-CloudTransferFieldValue $existingJob 'Status')
                    if ([string]::Equals($existingKey, $expectedTransferKey, [System.StringComparison]::OrdinalIgnoreCase) -and $existingStatus -notin @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded')) {
                        $existingActive = $existingJob
                        break
                    }
                }
                if ($existingActive) {
                    $alreadyTrackedCount++
                    $alreadyTrackedBytes += $fSize
                }
            }
        }
    }

    # Persist durable queue and deduplication ledger once for the whole batch
    Save-DurableTransferQueue | Out-Null
    Save-CloudDedupLedger

    return [ordered]@{
        TotalDropped   = $expandedItems.Count
        SkippedCount   = $skippedFiles.Count
        SkippedBytes   = $skippedBytes
        QueuedCount    = $queuedJobs.Count + $alreadyTrackedCount
        NewlyQueuedCount = $queuedJobs.Count
        AlreadyTrackedCount = $alreadyTrackedCount
        AlreadyTrackedBytes = $alreadyTrackedBytes
        QueuedBytes    = $queuedBytes
        BatchId        = $batchId
        BatchName      = $bName
        SkippedFiles   = @($skippedFiles.ToArray())
        QueuedJobs     = @($queuedJobs.ToArray())
    }
}

# ==============================================================================
# BATCH TELEMETRY & SUMMARY
# ==============================================================================

function Get-CloudTransferBatchSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$BatchId
    )

    $batchItems = @($script:CloudTransferQueue | Where-Object {
        $_.ContainsKey('BatchId') -and $_['BatchId'] -eq $BatchId
    })

    if ($batchItems.Count -eq 0) {
        return $null
    }

    $batchName = [string]$batchItems[0]['BatchName']
    $totalFiles = $batchItems.Count
    $totalBytes = 0L
    $bytesTransferred = 0L
    $queuedCount = 0
    $uploadingCount = 0
    $awaitingCount = 0
    $completedCount = 0
    $failedCount = 0
    $cancelledCount = 0
    $attentionCount = 0
    $attentionItems = [System.Collections.Generic.List[object]]::new()

    foreach ($item in $batchItems) {
        $st = [string]$item['Status']
        $fSize = [int64]$item['FileSizeBytes']
        $bTrans = [int64]$item['BytesTransferred']
        $totalBytes += $fSize

        switch ($st) {
            'Queued' { $queuedCount++; $bytesTransferred += $bTrans }
            'Staging' { $queuedCount++; $bytesTransferred += $bTrans }
            'Staged' { $queuedCount++; $bytesTransferred += $bTrans }
            'Waiting for network/provider' { $queuedCount++; $bytesTransferred += $bTrans }
            'Uploading' { $uploadingCount++; $bytesTransferred += $bTrans }
            'Upload pending remote confirmation' { $awaitingCount++; $bytesTransferred += [Math]::Max($bTrans, $fSize) }
            'Awaiting remote confirmation' { $awaitingCount++; $bytesTransferred += [Math]::Max($bTrans, $fSize) }
            'Verifying remote file' { $awaitingCount++; $bytesTransferred += [Math]::Max($bTrans, $fSize) }
            'Completed and remotely confirmed' { $completedCount++; $bytesTransferred += $fSize }
            'Failed' {
                $failedCount++
                $bytesTransferred += $bTrans
                $attentionItems.Add([ordered]@{
                    FileName = [string]$item['FileName']
                    RelativePath = [string]$item['RelativePath']
                    Status = $st
                    LastError = if ($item.ContainsKey('LastError')) { [string]$item['LastError'] } else { '' }
                })
            }
            'Cancelled' { $cancelledCount++; $bytesTransferred += $bTrans }
            default {
                if ($st -like 'Needs attention*' -or $st -eq 'Superseded') {
                    $attentionCount++
                    $bytesTransferred += $bTrans
                    $attentionItems.Add([ordered]@{
                        FileName = [string]$item['FileName']
                        RelativePath = [string]$item['RelativePath']
                        Status = $st
                        LastError = if ($item.ContainsKey('LastError')) { [string]$item['LastError'] } else { '' }
                    })
                } else {
                    $queuedCount++
                    $bytesTransferred += $bTrans
                }
            }
        }
    }

    $pct = 0.0
    if ($totalBytes -gt 0L) {
        $pct = [Math]::Min(100.0, [Math]::Round(($bytesTransferred / [double]$totalBytes) * 100.0, 1))
    } elseif ($totalFiles -gt 0) {
        $pct = [Math]::Min(100.0, [Math]::Round(($completedCount / [double]$totalFiles) * 100.0, 1))
    }

    $isComplete = ($totalFiles -gt 0 -and ($completedCount + $failedCount + $cancelledCount + $attentionCount) -eq $totalFiles)

    return [ordered]@{
        BatchId = $BatchId
        BatchName = $batchName
        TotalFiles = $totalFiles
        TotalBytes = $totalBytes
        QueuedCount = $queuedCount
        UploadingCount = $uploadingCount
        AwaitingConfirmationCount = $awaitingCount
        CompletedCount = $completedCount
        FailedCount = $failedCount
        CancelledCount = $cancelledCount
        AttentionCount = $attentionCount
        AttentionItems = $attentionItems.ToArray()
        BytesTransferred = $bytesTransferred
        OverallPercentage = $pct
        IsComplete = $isComplete
    }
}

function Stop-CloudTransferBatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$BatchId
    )

    $cancelledAny = $false
    foreach ($item in @($script:CloudTransferQueue)) {
        if ($item.ContainsKey('BatchId') -and $item['BatchId'] -eq $BatchId -and $item['Status'] -notin @('Completed and remotely confirmed', 'Failed', 'Cancelled', 'Superseded') -and $item['Status'] -notlike 'Needs attention*') {
            if ($item.ContainsKey('JobId') -and $item['JobId']) {
                try { Stop-CloudTransfer -JobId [string]$item['JobId'] | Out-Null } catch { }
            }
            $item['Status'] = 'Cancelled'
            $item['CompletedUtc'] = [DateTime]::UtcNow
            $cancelledAny = $true
        }
    }

    if ($cancelledAny) {
        Save-DurableTransferQueue | Out-Null
    }

    return $cancelledAny
}

# ==============================================================================
# STARTUP CRASH / RESTART RECOVERY
# ==============================================================================

function Get-CloudTransferJobDestinationPath {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Job)

    $destItemName = [string](Get-CloudTransferFieldValue $Job 'FileName')
    if ([string]::IsNullOrWhiteSpace($destItemName)) {
        $sourcePath = [string](Get-CloudTransferFieldValue $Job 'SourcePath')
        if ($sourcePath.Contains('/')) {
            $destItemName = $sourcePath.Substring($sourcePath.LastIndexOf('/') + 1)
        } else {
            $destItemName = [System.IO.Path]::GetFileName($sourcePath)
        }
    }

    $destinationFilePath = [string](Get-CloudTransferFieldValue $Job 'DestinationFilePath')
    if (-not [string]::IsNullOrWhiteSpace($destinationFilePath)) { return $destinationFilePath }

    $destinationPath = [string](Get-CloudTransferFieldValue $Job 'DestinationPath')
    if (-not [string]::IsNullOrWhiteSpace($destinationPath)) {
        return "$destinationPath/$destItemName"
    }
    return $destItemName
}

function Test-CloudTransferJobDestination {
    <#
    .SYNOPSIS
    Verifies the intended destination of a persisted job.

    Uploads and cloud copies verify the remote object. Downloads verify the local
    file. The operation comes from the persisted record, never from the path shape.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Job)

    $operation = Get-CloudTransferJobOperation -Job $Job
    if (-not $operation.IsValid) { return $null }

    $destinationPath = Get-CloudTransferJobDestinationPath -Job $Job
    $size = [int64](Get-CloudTransferFieldValue $Job 'FileSizeBytes')
    $sourcePath = [string](Get-CloudTransferFieldValue $Job 'SourcePath')
    $destinationAccount = Get-CloudTransferFieldValue $Job 'DestinationAccount'

    if ($operation.OperationType -eq 'Download') {
        return Test-RemoteCloudFileVerification -Account $destinationAccount -RemotePath $destinationPath -ExpectedSizeBytes $size -LocalSourcePath ''
    }
    return Test-RemoteCloudFileVerification -Account $destinationAccount -RemotePath $destinationPath -ExpectedSizeBytes $size -LocalSourcePath $sourcePath
}

function Invoke-StartupTransferQueueRecovery {
    [CmdletBinding()]
    param()

    # Load persistent queue from disk
    $null = Load-DurableTransferQueue
    $script:TransferQueueStateUnavailable = $false
    $recoveredCount = 0
    $confirmedCount = 0
    $resetCount = 0
    $reconciliationCount = 0

    $now = [DateTime]::UtcNow

    # Build one live inventory per destination account and parent folder for
    # the pending batch. Recovery used to issue the same provider listing once
    # per interrupted file, which made startup slow and repeated work offline.
    $recoveryGroups = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    $recoveryInventoryMaps = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    if ((Get-Command Get-RemoteFileInventoryMap -ErrorAction SilentlyContinue) -and (Get-Command Classify-TransferCandidate -ErrorAction SilentlyContinue)) {
        foreach ($candidateItem in @($script:CloudTransferQueue)) {
            $candidateStatus = [string]$candidateItem['Status']
            if ($candidateStatus -in @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded')) { continue }
            $candidateAccount = if ($candidateItem.ContainsKey('DestinationAccount')) { $candidateItem['DestinationAccount'] } else { $null }
            if (-not $candidateAccount) { continue }
            $candidateAccountId = if ($candidateItem.ContainsKey('DestinationAccountId') -and $candidateItem['DestinationAccountId']) { [string]$candidateItem['DestinationAccountId'] } else { [string](Get-CloudTransferFieldValue $candidateAccount 'Id') }
            $candidateProviderId = if ($candidateItem.ContainsKey('DestinationProvider') -and $candidateItem['DestinationProvider']) { [string]$candidateItem['DestinationProvider'] } else { [string](Get-CloudTransferFieldValue $candidateAccount 'ProviderId') }
            if (-not $candidateAccountId -or $candidateProviderId -eq 'local') { continue }
            $candidateDestination = (Get-CloudTransferJobDestinationPath -Job $candidateItem).Replace('\', '/')
            $candidateParent = if ($candidateDestination.Contains('/')) { $candidateDestination.Substring(0, $candidateDestination.LastIndexOf('/')).Replace('\', '/') } else { '' }
            $groupKey = '{0}|{1}' -f $candidateAccountId, $candidateProviderId
            if (-not $recoveryGroups.ContainsKey($groupKey)) {
                $recoveryGroups[$groupKey] = @{
                    Account = $candidateAccount
                    Folders = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
                }
            }
            [void]$recoveryGroups[$groupKey]['Folders'].Add($candidateParent)
        }

        foreach ($groupKey in $recoveryGroups.Keys) {
            $group = $recoveryGroups[$groupKey]
            $groupFolders = @($group['Folders'])
            try {
                $recoveryInventoryMaps[$groupKey] = Get-RemoteFileInventoryMap `
                    -DestinationAccount $group['Account'] `
                    -DestinationFolderPaths $groupFolders `
                    -BypassLedger
            } catch {
                $unavailableMap = [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::Ordinal)
                foreach ($folderPath in $groupFolders) {
                    $scopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", $folderPath
                    $unavailableMap[$scopeKey] = [ordered]@{ Name = ''; RelPath = $folderPath; SizeBytes = 0L; Format = ''; Extension = ''; Source = 'LiveProviderInventoryUnavailableScope' }
                }
                $recoveryInventoryMaps[$groupKey] = $unavailableMap
            }
        }
    }

    foreach ($item in @($script:CloudTransferQueue)) {
        $status = [string]$item['Status']
        if ($status -in @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded')) { continue }
        $startupDedupCheck = $null

        # Pre-transfer deduplication check on startup recovery:
        # If the file is already confirmed in the cloud with identical format and size, reconcile to Completed immediately.
        if ((Get-Command Get-RemoteFileInventoryMap -ErrorAction SilentlyContinue) -and (Get-Command Classify-TransferCandidate -ErrorAction SilentlyContinue)) {
            $destAcc = if ($item.ContainsKey('DestinationAccount')) { $item['DestinationAccount'] } else { $null }
            $dstAccId = if ($item.ContainsKey('DestinationAccountId') -and $item['DestinationAccountId']) { [string]$item['DestinationAccountId'] } else { [string](Get-CloudTransferFieldValue $destAcc 'Id') }
            $dstProvId = if ($item.ContainsKey('DestinationProvider') -and $item['DestinationProvider']) { [string]$item['DestinationProvider'] } else { [string](Get-CloudTransferFieldValue $destAcc 'ProviderId') }
            $destFileRel = if ($item.ContainsKey('DestinationFilePath') -and $item['DestinationFilePath']) { [string]$item['DestinationFilePath'] } else { [string]$item['FileName'] }
            $destFileRel = $destFileRel.Replace('\', '/')
            $fileSize = if ($item.ContainsKey('FileSizeBytes')) { [int64]$item['FileSizeBytes'] } else { 0L }
            $srcPath = if ($item.ContainsKey('SourcePath')) { [string]$item['SourcePath'] } else { '' }
            $groupKey = '{0}|{1}' -f $dstAccId, $dstProvId
            $jobOperation = Get-CloudTransferJobOperation -Job $item

            if ($dstAccId -and $destFileRel -and $fileSize -ge 0L -and $recoveryInventoryMaps.ContainsKey($groupKey)) {
                try {
                    if ($jobOperation.IsValid -and $jobOperation.OperationType -eq 'CloudCopy') {
                        $recoveryMap = $recoveryInventoryMaps[$groupKey]
                        if ($recoveryMap.ContainsKey($destFileRel)) {
                            $remoteEntry = $recoveryMap[$destFileRel]
                            if (-not [bool]$remoteEntry['IsDirectory'] -and [int64]$remoteEntry['SizeBytes'] -eq $fileSize) {
                                $startupDedupCheck = [ordered]@{
                                    Status = 'AlreadyInCloud'
                                    IsPresent = $true
                                    Reason = 'Restart recovery found the exact destination path and byte size.'
                                }
                            } else {
                                $startupDedupCheck = [ordered]@{
                                    Status = 'SizeMismatch'
                                    IsPresent = $false
                                    Reason = 'The destination path exists with a different type or byte size.'
                                }
                            }
                        } else {
                            $destParentRel = if ($destFileRel.Contains('/')) { $destFileRel.Substring(0, $destFileRel.LastIndexOf('/')) } else { '' }
                            $scopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", $destParentRel
                            $scopeSource = if ($recoveryMap.ContainsKey($scopeKey)) { [string]$recoveryMap[$scopeKey]['Source'] } else { 'LiveProviderInventoryUnavailableScope' }
                            $startupDedupCheck = [ordered]@{
                                Status = if ($scopeSource -eq 'LiveProviderInventoryUnavailableScope') { 'Unavailable' } else { 'New' }
                                IsPresent = $false
                                Reason = if ($scopeSource -eq 'LiveProviderInventoryUnavailableScope') { 'Destination inventory is unavailable during restart recovery.' } else { 'No file exists at the exact destination path.' }
                            }
                        }
                    } elseif ($jobOperation.IsValid -and $jobOperation.OperationType -eq 'Upload' -and (Test-Path -LiteralPath $srcPath -PathType Leaf)) {
                        $startupDedupCheck = Classify-TransferCandidate `
                            -LocalFilePath $srcPath `
                            -DestinationRelativePath $destFileRel `
                            -RemoteInventoryMap $recoveryInventoryMaps[$groupKey] `
                            -DestinationAccount $destAcc
                    } elseif (Get-Command Test-RemoteCloudFileDeduplication -ErrorAction SilentlyContinue) {
                        $startupDedupCheck = Test-RemoteCloudFileDeduplication `
                            -AccountId $dstAccId `
                            -ProviderId $dstProvId `
                            -RemotePath $destFileRel `
                            -LocalSizeBytes $fileSize `
                            -LocalFilePath $srcPath `
                            -Account $destAcc `
                            -RequireLiveCheck
                    }

                    if ($startupDedupCheck -and $startupDedupCheck.Status -eq 'AlreadyInCloud') {
                        $item['Status'] = 'Completed and remotely confirmed'
                        $item['Percentage'] = 100.0
                        $item['BytesTransferred'] = $fileSize
                        $item['CompletedUtc'] = $now
                        $item['WorkerPid'] = 0
                        $item['WorkerLeaseUtc'] = $null
                        $item['JobId'] = ''
                        $item['ReconciliationStatus'] = 'None'
                        $item['VerificationType'] = 'PreTransferDeduplication'
                        $item['LastError'] = [string]$startupDedupCheck.Reason
                        $confirmedCount++
                        continue
                    }
                } catch { }
            } elseif ($dstProvId -ne 'local' -and $dstAccId -and $destFileRel -and (Get-Command Test-RemoteCloudFileDeduplication -ErrorAction SilentlyContinue)) {
                try {
                    $startupDedupCheck = Test-RemoteCloudFileDeduplication `
                        -AccountId $dstAccId `
                        -ProviderId $dstProvId `
                        -RemotePath $destFileRel `
                        -LocalSizeBytes $fileSize `
                        -LocalFilePath $srcPath `
                        -Account $destAcc `
                        -RequireLiveCheck
                    if ($startupDedupCheck.IsPresent) {
                        $item['Status'] = 'Completed and remotely confirmed'
                        $item['Percentage'] = 100.0
                        $item['BytesTransferred'] = $fileSize
                        $item['CompletedUtc'] = $now
                        $item['WorkerPid'] = 0
                        $item['WorkerLeaseUtc'] = $null
                        $item['JobId'] = ''
                        $item['ReconciliationStatus'] = 'None'
                        $item['VerificationType'] = 'PreTransferDeduplication'
                        $item['LastError'] = [string]$startupDedupCheck.Reason
                        $confirmedCount++
                        continue
                    }
                } catch { }
            }
        } elseif (Get-Command Test-RemoteCloudFileDeduplication -ErrorAction SilentlyContinue) {
            $destAcc = if ($item.ContainsKey('DestinationAccount')) { $item['DestinationAccount'] } else { $null }
            $dstAccId = if ($item.ContainsKey('DestinationAccountId') -and $item['DestinationAccountId']) { [string]$item['DestinationAccountId'] } else { [string](Get-CloudTransferFieldValue $destAcc 'Id') }
            $dstProvId = if ($item.ContainsKey('DestinationProvider') -and $item['DestinationProvider']) { [string]$item['DestinationProvider'] } else { [string](Get-CloudTransferFieldValue $destAcc 'ProviderId') }
            $destFileRel = if ($item.ContainsKey('DestinationFilePath') -and $item['DestinationFilePath']) { [string]$item['DestinationFilePath'] } else { [string]$item['FileName'] }
            $destFileRel = $destFileRel.Replace('\', '/')
            $fileSize = if ($item.ContainsKey('FileSizeBytes')) { [int64]$item['FileSizeBytes'] } else { 0L }
            $srcPath = if ($item.ContainsKey('SourcePath')) { [string]$item['SourcePath'] } else { '' }
            if ($dstAccId -and $destFileRel -and $fileSize -ge 0L) {
                try {
                    $startupDedupCheck = Test-RemoteCloudFileDeduplication -AccountId $dstAccId -ProviderId $dstProvId -RemotePath $destFileRel -LocalSizeBytes $fileSize -LocalFilePath $srcPath -Account $destAcc -RequireLiveCheck
                    if ($startupDedupCheck.IsPresent) {
                        $item['Status'] = 'Completed and remotely confirmed'
                        $item['Percentage'] = 100.0
                        $item['BytesTransferred'] = $fileSize
                        $item['CompletedUtc'] = $now
                        $item['WorkerPid'] = 0
                        $item['WorkerLeaseUtc'] = $null
                        $item['JobId'] = ''
                        $item['ReconciliationStatus'] = 'None'
                        $item['VerificationType'] = 'PreTransferDeduplication'
                        $item['LastError'] = [string]$startupDedupCheck.Reason
                        $confirmedCount++
                        continue
                    }
                } catch { }
            }
        }

        $op = if ($item.ContainsKey('OperationType')) { [string]$item['OperationType'] } else { '' }
        $dir = if ($item.ContainsKey('Direction')) { [string]$item['Direction'] } else { '' }
        $recStatus = if ($item.ContainsKey('ReconciliationStatus')) { [string]$item['ReconciliationStatus'] } else { '' }
        if ($status -eq 'Queued' -and -not [string]::IsNullOrWhiteSpace($op) -and $op -ne 'Unknown' -and -not [string]::IsNullOrWhiteSpace($dir) -and $dir -ne 'Unknown' -and $recStatus -ne 'Required') {
            continue
        }

        $jobOperation = Get-CloudTransferJobOperation -Job $item
        $skipOperationValidation = $false
        if (-not $jobOperation.IsValid) {
            # A local-to-local record is not a cloud operation, but the test harness
            # and some legacy flows use local paths as stand-ins for remote storage.
            # Attempt direct destination verification before marking for reconciliation.
            $isBothLocal = [string]$jobOperation.Reason -match '(?i)both local'
            if ($isBothLocal) {
                $vRes = $null
                try {
                    $vRes = Test-RemoteCloudFileVerification -Account $item['DestinationAccount'] -RemotePath (Get-CloudTransferJobDestinationPath -Job $item) -ExpectedSizeBytes ([int64]$item['FileSizeBytes']) -LocalSourcePath ([string]$item['SourcePath'])
                } catch { }
                if ($null -ne $vRes) {
                    # Treat as a normal recovery job: bypass operation validation and
                    # verify against the local destination path.
                    $skipOperationValidation = $true
                }
            }
            if (-not $skipOperationValidation) {
                if ($status -ne 'Needs reconciliation: operation unresolved') {
                    if ([string]::IsNullOrWhiteSpace([string]$item['StatusBeforeReconciliation'])) {
                        $item['StatusBeforeReconciliation'] = $status
                    }
                    $item['Status'] = 'Needs reconciliation: operation unresolved'
                    $item['ReconciliationStatus'] = 'Required'
                    $item['LastError'] = [string]$jobOperation.Reason
                    $item['JobId'] = ''
                    $item['WorkerPid'] = 0
                    $item['WorkerLeaseUtc'] = $null
                    $reconciliationCount++
                }
                continue
            }
        }

        if ($status -in @('Uploading', 'Staging', 'Waiting for network/provider', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')) {
            $recoveredCount++
            # Reconcile against the intended destination only.
            $vRes = $null
            try {
                if ($startupDedupCheck -and $startupDedupCheck.Status -eq 'Unavailable') {
                    $vRes = [ordered]@{
                        Verified = $false
                        Status = 'Unavailable'
                        Reason = [string]$startupDedupCheck.Reason
                    }
                } elseif ($startupDedupCheck -and $startupDedupCheck.Status -in @('New', 'SizeMismatch', 'FormatMismatch', 'PathMismatch')) {
                    $vRes = [ordered]@{
                        Verified = $false
                        Status = 'Failed'
                        Reason = "not found or size mismatch: $([string]$startupDedupCheck.Reason)"
                    }
                } elseif ($skipOperationValidation) {
                    $vRes = Test-RemoteCloudFileVerification -Account $item['DestinationAccount'] -RemotePath (Get-CloudTransferJobDestinationPath -Job $item) -ExpectedSizeBytes ([int64]$item['FileSizeBytes']) -LocalSourcePath ([string]$item['SourcePath'])
                } else {
                    $vRes = Test-CloudTransferJobDestination -Job $item
                }
            } catch { }

            if ($vRes -and $vRes['Verified']) {
                $item['Status'] = 'Completed and remotely confirmed'
                $item['Percentage'] = 100.0
                if ($item.ContainsKey('FileSizeBytes') -and [int64]$item['FileSizeBytes'] -gt 0L) {
                    $item['BytesTransferred'] = [int64]$item['FileSizeBytes']
                }
                $item['CompletedUtc'] = $now
                $item['WorkerPid'] = 0
                $item['WorkerLeaseUtc'] = $null
                $item['ReconciliationStatus'] = 'None'
                if ($vRes.Contains('RemoteHash')) {
                    $item['RemoteHash'] = [string]$vRes['RemoteHash']
                }
                if ($vRes.Contains('VerificationType')) {
                    $item['VerificationType'] = [string]$vRes['VerificationType']
                }
                $confirmedCount++
            } elseif ($vRes -and $vRes['Status'] -eq 'Failed' -and [string]$vRes['Reason'] -match '(?i)(not found|size mismatch)') {
                # The destination answered, but the expected object is absent or incomplete.
                # Retry within the existing bounded budget; never reset it on reboot.
                $item['WorkerPid'] = 0
                $item['WorkerLeaseUtc'] = $null
                $item['JobId'] = ''
                $retries = [int]$item['RetryCount']
                $maxRetries = [int]$item['MaxRetries']
                if ($retries -lt $maxRetries) {
                    $item['RetryCount'] = $retries + 1
                    $item['NextRetryUtc'] = $now.AddSeconds((Get-TransferRetryDelaySeconds -RetryCount ([int]$item['RetryCount']) -ErrorMessage ([string]$vRes['Reason'])))
                    $item['Status'] = 'Waiting for network/provider'
                    $item['LastError'] = [string]$vRes['Reason']
                } else {
                    $item['Status'] = 'Failed'
                    $item['LastError'] = "Restart recovery found an absent or incomplete destination object after retry limit: $($vRes['Reason'])"
                    $item['CompletedUtc'] = $null
                }
                $resetCount++
            } else {
                # A failed or unavailable destination check is not proof that no object exists.
                # Keep the job in verification state and retry verification with backoff.
                $item['Status'] = 'Awaiting remote confirmation'
                $item['JobId'] = ''
                $item['WorkerPid'] = 0
                $item['WorkerLeaseUtc'] = $null
                $item['VerificationRetryCount'] = [int]$item['VerificationRetryCount'] + 1
                $item['LastError'] = if ($vRes -and $vRes['Reason']) { [string]$vRes['Reason'] } else { 'Destination state could not be verified after restart.' }
                if ([int]$item['VerificationRetryCount'] -ge 6) {
                    $item['Status'] = 'Needs attention: remote verification unavailable'
                } else {
                    $item['NextRetryUtc'] = $now.AddSeconds((Get-TransferRetryDelaySeconds -RetryCount ([int]$item['VerificationRetryCount']) -ErrorMessage ([string]$item['LastError'])))
                }
                $resetCount++
            }
        }
    }

    if ($recoveredCount -gt 0 -or $reconciliationCount -gt 0 -or $confirmedCount -gt 0 -or $resetCount -gt 0) {
        Save-DurableTransferQueue | Out-Null
        if (Get-Command Save-CloudDedupLedger -ErrorAction SilentlyContinue) {
            try { Save-CloudDedupLedger } catch { }
        }
    }

    return [ordered]@{
        RecoveredCount      = $recoveredCount
        ConfirmedCount      = $confirmedCount
        ResetCount          = $resetCount
        ReconciliationCount = $reconciliationCount
    }
}

# ==============================================================================
# RESILIENT MULTI-FILE TRANSFER QUEUE MANAGER
# ==============================================================================

function Add-CloudTransferQueueItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$SourceAccount,

        [Parameter(Mandatory = $true)]
        [string]$SourcePath,

        [Parameter(Mandatory = $true)]
        [object]$DestinationAccount,

        [Parameter(Mandatory = $false)]
        [string]$DestinationPath = '',

        [ValidateSet('Overwrite', 'Skip', 'Rename')]
        [string]$ConflictAction = 'Skip',

        [switch]$IsMove,

        [int]$MaxRetries = 3,

        [int64]$FileSizeBytes = 0L,

        [string]$BandwidthLimit = '',

        [string]$BatchId = '',

        [string]$BatchName = '',

        [string]$RelativePath = '',

        # Revision of the source at queue time. For a local source it is read from
        # the file itself when the caller does not supply it, so a changed file is a
        # different logical transfer rather than a silently suppressed duplicate.
        [string]$SourceLastWriteUtc = '',

        # Explicit intent. When omitted the operation is resolved from the two
        # account providers; an unresolved endpoint is paused, never guessed.
        [ValidateSet('Upload', 'Download', 'CloudCopy', '')]
        [string]$OperationType = '',

        [string]$Origin = 'UserRequest',

        [string]$PreviousJobId = '',

        # Only an explicit user retry may create a second attempt for a terminal job.
        [switch]$AllowNewAttempt,

        # Callers that add many jobs (startup cache adoption) persist once themselves
        # instead of rewriting the durable state file for every single job.
        [switch]$SkipPersist
    )

    $queueId = "queue_" + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $cleanSrc = Normalize-CloudPath -Path $SourcePath
    $fileName = if ($cleanSrc.Contains('/')) { $cleanSrc.Substring($cleanSrc.LastIndexOf('/') + 1) } else { $cleanSrc }

    $srcAccId = [string](Get-CloudTransferFieldValue $SourceAccount 'Id')
    $dstAccId = [string](Get-CloudTransferFieldValue $DestinationAccount 'Id')
    $dstProvId = Get-CloudTransferProviderId $DestinationAccount

    $operation = Resolve-CloudTransferOperation `
        -SourceAccount $SourceAccount `
        -SourcePath $SourcePath `
        -DestinationAccount $DestinationAccount `
        -DestinationPath $DestinationPath `
        -DestinationFilePath $(if ($DestinationPath) { Normalize-CloudPath "$DestinationPath/$fileName" } else { $fileName }) `
        -DeclaredOperationType $OperationType

    $resolvedOperation = [string]$operation.OperationType
    $resolvedDirection = [string]$operation.Direction
    $resolvedDestinationFilePath = if ($resolvedOperation -eq 'Download') {
        # A download's destination is a concrete local file, not a remote-style
        # "<dir>/<name>" pair. Persist the caller's intended local target verbatim.
        if ($DestinationPath) { $DestinationPath } else { $fileName }
    } elseif ($DestinationPath) {
        Normalize-CloudPath "$DestinationPath/$fileName"
    } else {
        $fileName
    }
    $resolvedDestinationDirectory = if ($resolvedOperation -eq 'Download') {
        try { [System.IO.Path]::GetDirectoryName($resolvedDestinationFilePath) } catch { '' }
    } else {
        $DestinationPath
    }

    if ($operation.IsValid -and $resolvedOperation -eq 'CloudCopy' -and
        (Test-CloudTransferSameRemoteObject -SourceAccount $SourceAccount -SourcePath $SourcePath `
            -DestinationAccount $DestinationAccount -DestinationFilePath $resolvedDestinationFilePath)) {
        throw 'Source and destination identify the same cloud object; no transfer is needed.'
    }

    $effectiveSourceLastWriteUtc = $SourceLastWriteUtc
    if ([string]::IsNullOrWhiteSpace($effectiveSourceLastWriteUtc) -and $operation.IsValid -and [string]$operation.SourceProvider -eq 'local') {
        try {
            if (Test-Path -LiteralPath $SourcePath -PathType Leaf) {
                $effectiveSourceLastWriteUtc = ([System.IO.FileInfo]::new($SourcePath)).LastWriteTimeUtc.ToString('o')
            }
        } catch { }
    }

    $transferKey = Get-CloudTransferLogicalKey `
        -OperationType $(if ($operation.IsValid) { $resolvedOperation } else { 'Unknown' }) `
        -SourceProvider ([string]$operation.SourceProvider) `
        -SourceAccountId $srcAccId `
        -SourcePath $SourcePath `
        -DestinationProvider ([string]$operation.DestinationProvider) `
        -DestinationAccountId $dstAccId `
        -DestinationFilePath $resolvedDestinationFilePath `
        -FileSizeBytes $FileSizeBytes `
        -SourceLastWriteUtc $effectiveSourceLastWriteUtc

    # A logical transfer is identified by operation + both endpoints + revision.
    # Repeated discovery of the same intended operation must never enqueue a second
    # worker, and a terminal job must not be revived implicitly.
    $existingJob = $null
    $terminalExistingJob = $null
    foreach ($existing in @($script:CloudTransferQueue)) {
        if ($null -eq $existing) { continue }
        $existingKey = [string](Get-CloudTransferFieldValue $existing 'TransferKey')
        if ($existingKey -and [string]::Equals($existingKey, $transferKey, [System.StringComparison]::OrdinalIgnoreCase)) {
            $existingStatus = [string](Get-CloudTransferFieldValue $existing 'Status')
            $terminal = $existingStatus -in @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded') -or $existingStatus -like 'Needs attention*'
            if ($terminal) {
                if ($null -eq $terminalExistingJob) { $terminalExistingJob = $existing }
                continue
            }
            $existingJob = $existing
            break
        }
    }
    if ($null -eq $existingJob) { $existingJob = $terminalExistingJob }
    if ($null -ne $existingJob) {
        $existingStatus = [string](Get-CloudTransferFieldValue $existingJob 'Status')
        $terminal = $existingStatus -in @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded') -or $existingStatus -like 'Needs attention*'
        if (-not ($terminal -and $AllowNewAttempt)) {
            if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
                try {
                    Write-NSCloudLog -Severity 'Info' -Operation 'transfer-duplicate-suppressed' `
                        -Message "Suppressed a duplicate logical transfer for '$fileName' (existing status: $existingStatus)."
                } catch { }
            }
            return $null
        }
        if (-not $PreviousJobId) { $PreviousJobId = [string](Get-CloudTransferFieldValue $existingJob 'JobId') }
    }

    $initialStatus = if ($operation.IsValid) { 'Queued' } else { 'Needs reconciliation: operation unresolved' }
    $reconciliationStatus = if ($operation.IsValid) { 'None' } else { 'Required' }

    $item = [hashtable]::Synchronized(@{
        JobId = $queueId
        QueueId = $queueId
        BatchId = $BatchId
        BatchName = $BatchName
        TransferKey = $transferKey
        OperationType = $(if ($operation.IsValid) { $resolvedOperation } else { 'Unknown' })
        Direction = $(if ($operation.IsValid) { $resolvedDirection } else { 'Unknown' })
        SourceProvider = [string]$operation.SourceProvider
        DestinationProvider = [string]$operation.DestinationProvider
        SourceAccountId = $srcAccId
        DestinationAccountId = $dstAccId
        Origin = $Origin
        PreviousJobId = $PreviousJobId
        ReconciliationStatus = $reconciliationStatus
        StatusBeforeReconciliation = ''
        StagedCleanupStatus = 'NotRequired'
        StagedCleanupRetryAfterUtc = ''
        ClearWhenStagedCleanupCompletes = $false
        # AccountId/ProviderId remain the destination aliases expected by the
        # existing Transfer Center and pending-summary code.
        AccountId = $dstAccId
        ProviderId = $dstProvId
        SourceAccount = $SourceAccount
        SourcePath = $SourcePath
        DestinationAccount = $DestinationAccount
        DestinationPath = $DestinationPath
        DestinationFilePath = $resolvedDestinationFilePath
        DestinationDirectory = $resolvedDestinationDirectory
        RelativePath = if ($RelativePath) { $RelativePath } else { $fileName }
        ConflictAction = $ConflictAction
        IsMove = [bool]$IsMove
        SourceLastWriteUtc = $effectiveSourceLastWriteUtc
        Status = $initialStatus
        RetryCount = 0
        VerificationRetryCount = 0
        MaxRetries = $MaxRetries
        NextRetryUtc = [DateTime]::MinValue
        EnqueuedUtc = [DateTime]::UtcNow
        StartedUtc = $null
        CompletedUtc = $null
        LastProgressUtc = $null
        WorkerPid = 0
        WorkerLeaseUtc = $null
        LastError = if ($operation.IsValid) { '' } else { [string]$operation.Reason }
        FileName = $fileName
        FileSizeBytes = $FileSizeBytes
        BytesTransferred = 0L
        Percentage = 0.0
        SmoothedSpeed = 0.0
        EtaSeconds = $null
        BandwidthLimit = $BandwidthLimit
    })

    [void]$script:CloudTransferQueue.Add($item)
    if (-not $SkipPersist) {
        try {
            Save-DurableTransferQueue | Out-Null
        } catch {
            [void]$script:CloudTransferQueue.Remove($item)
            throw
        }
    }
    return $item
}

function Get-CloudTransferAccountKey {
    [CmdletBinding()]
    param(
        [string]$AccountId = '',
        [string]$ProviderId = ''
    )

    # Cache directories are named "<provider>_<accountId>", while account records may
    # store either form. Both sides of a staged/queue comparison use this one key.
    $normalized = ([string]$AccountId).Trim().ToLowerInvariant()
    $provider = ([string]$ProviderId).Trim().ToLowerInvariant()
    if ($provider -and $normalized.StartsWith("$provider`_", [System.StringComparison]::OrdinalIgnoreCase)) {
        $normalized = $normalized.Substring($provider.Length + 1)
    }
    return $normalized
}

function Get-CloudTransferStagedIdentity {
    [CmdletBinding()]
    param(
        [string]$AccountId = '',
        [string]$ProviderId = '',
        [string]$RelativePath = ''
    )

    # Must stay byte-identical to the identity built inside Get-CloudTransferPendingSummary
    # so an adopted job is recognized as covering its staged source.
    $normalized = Get-CloudTransferAccountKey -AccountId $AccountId -ProviderId $ProviderId
    $path = ([string]$RelativePath).Replace('\', '/').Trim('/')
    return "$normalized|$path"
}

function Test-CloudTransferPathContainsReparsePoint {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    $cursor = ConvertTo-NormalizedFullPath -Path $Path
    if (-not $cursor) { return $true }
    $isCaseSensitiveFileSystem = ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix)
    $pathComparison = if ($isCaseSensitiveFileSystem) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }
    while (-not [string]::IsNullOrWhiteSpace($cursor)) {
        try {
            $attributes = [System.IO.File]::GetAttributes($cursor)
            if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $true }
        } catch {
            if (Test-Path -LiteralPath $cursor) { return $true }
        }
        $parent = [System.IO.Directory]::GetParent($cursor)
        if ($null -eq $parent) { break }
        $parentPath = [string]$parent.FullName
        if ([string]::Equals($parentPath, $cursor, $pathComparison)) { break }
        $cursor = $parentPath
    }
    return $false
}

function Get-CloudTransferVfsOwnershipState {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Account, [string]$AccountId = '')

    $driveLetter = [string](Get-CloudTransferFieldValue $Account 'DriveLetter')
    $providerId = Get-CloudTransferProviderId $Account
    if (-not $driveLetter -and $AccountId -and (Get-Command Get-CloudAccount -ErrorAction SilentlyContinue)) {
        try {
            $storedAccount = Get-CloudAccount -AccountId $AccountId
            $driveLetter = [string](Get-CloudTransferFieldValue $storedAccount 'DriveLetter')
        } catch { }
    }
    if (-not $AccountId -and -not $driveLetter) { return @{ Known = $false; Root = '' } }

    # Cleanup decisions are destructive and mount state can change between queue
    # ticks. Never reuse a cached "unmounted" result across mount lifecycle changes.
    $state = @{ Known = $false; Root = '' }
    try {
        if (Get-Command Get-VirtualDriveVfsStats -ErrorAction SilentlyContinue) {
            $vfsStats = Get-VirtualDriveVfsStats -DriveLetter $driveLetter -AccountId $AccountId -ProviderId $providerId
            $activeRoot = [string](Get-CloudTransferFieldValue $vfsStats 'DiskCachePath')
            if ([bool](Get-CloudTransferFieldValue $vfsStats 'IsActive') -and $activeRoot) {
                $state.Known = $true
                $state.Root = ConvertTo-NormalizedFullPath -Path $activeRoot
                return $state
            } elseif ([bool](Get-CloudTransferFieldValue $vfsStats 'IsActive')) {
                return $state
            }
        }
        if (Get-Command Get-VirtualDriveStatus -ErrorAction SilentlyContinue) {
            $mountStatus = Get-VirtualDriveStatus -DriveLetter $driveLetter -AccountId $AccountId -ProviderId $providerId
            if (-not [bool](Get-CloudTransferFieldValue $mountStatus 'IsMounted') -and
                -not [bool](Get-CloudTransferFieldValue $mountStatus 'ProcessRunning')) {
                $state.Known = $true
                $state.Root = ''
            }
        }
    } catch { }
    return $state
}

function Save-CloudTransferStagedCleanupCheckpointIfQueued {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][System.Collections.IDictionary]$Job)

    if (-not (Get-Command Save-DurableTransferQueue -ErrorAction SilentlyContinue)) { return }
    $queueId = [string](Get-CloudTransferFieldValue $Job 'QueueId')
    foreach ($queuedJob in @($script:CloudTransferQueue)) {
        if ([object]::ReferenceEquals($queuedJob, $Job) -or
            ($queueId -and [string](Get-CloudTransferFieldValue $queuedJob 'QueueId') -eq $queueId)) {
            Save-DurableTransferQueue | Out-Null
            return
        }
    }
}

function Invoke-ConfirmedStagedVfsSourceCleanup {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][System.Collections.IDictionary]$Job)

    if (-not [bool](Get-CloudTransferFieldValue $Job 'RecoveredFromVfsCache')) {
        $Job['StagedCleanupStatus'] = 'NotRequired'
        return @{ Success = $true; Status = 'NotRequired'; BytesRemoved = 0L; Reason = 'Source is not an adopted VFS cache file.' }
    }
    if ([string](Get-CloudTransferFieldValue $Job 'Status') -ne 'Completed and remotely confirmed') {
        return @{ Success = $false; Status = 'Pending: remote confirmation required'; BytesRemoved = 0L; Reason = 'The destination has not been remotely confirmed.' }
    }

    $previousStatus = [string](Get-CloudTransferFieldValue $Job 'StagedCleanupStatus')
    if ($previousStatus -in @('Removed', 'Already missing', 'NotRequired', 'Preserved: staged revision changed', 'Preserved: unverified staged metadata')) {
        return @{ Success = $true; Status = $previousStatus; BytesRemoved = 0L; Reason = 'The staged source is already settled.' }
    }

    $sourcePathRaw = [string](Get-CloudTransferFieldValue $Job 'StagedSourcePath')
    if ([string]::IsNullOrWhiteSpace($sourcePathRaw)) {
        $Job['StagedCleanupStatus'] = 'Pending: staged path is unavailable'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The durable job has no staged source path.' }
    }

    $destinationAccount = Get-CloudTransferFieldValue $Job 'DestinationAccount'
    $accountId = [string](Get-CloudTransferFieldValue $Job 'AccountId')
    $providerId = ([string](Get-CloudTransferFieldValue $Job 'ProviderId')).ToLowerInvariant()
    if (-not $accountId) { $accountId = [string](Get-CloudTransferFieldValue $destinationAccount 'Id') }
    if (-not $providerId) { $providerId = (Get-CloudTransferProviderId $destinationAccount).ToLowerInvariant() }
    if ($providerId -notin @('gdrive', 'terabox', 'vps', 'proton', 'mega', 's3')) {
        $Job['StagedCleanupStatus'] = 'Pending: provider namespace is not recognized'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The provider namespace could not be validated.' }
    }

    $settings = Get-NSCloudDriveSettings
    $cacheBase = [string](Get-CloudTransferFieldValue $destinationAccount 'CacheDirectory')
    if ([string]::IsNullOrWhiteSpace($cacheBase)) { $cacheBase = [string](Get-CloudTransferFieldValue $settings 'CacheDirectory') }
    if ([string]::IsNullOrWhiteSpace($cacheBase)) {
        $cacheBase = if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) {
            $homeDir = if ($env:HOME) { $env:HOME } else { [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::UserProfile) }
            Join-Path $homeDir 'CloudCache'
        } else { 'D:\CloudCache' }
    }

    $normalizedBase = ConvertTo-NormalizedFullPath -Path $cacheBase
    $normalizedSource = ConvertTo-NormalizedFullPath -Path $sourcePathRaw
    if (-not $normalizedBase -or -not $normalizedSource -or -not (Test-Path -LiteralPath $normalizedBase -PathType Container)) {
        $Job['StagedCleanupStatus'] = 'Pending: cache root is unavailable'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The configured cache root could not be resolved.' }
    }

    $isCaseSensitiveFileSystem = ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix)
    $pathComparison = if ($isCaseSensitiveFileSystem) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }
    $nameComparer = if ($isCaseSensitiveFileSystem) { [System.StringComparer]::Ordinal } else { [System.StringComparer]::OrdinalIgnoreCase }
    $accountNames = [System.Collections.Generic.HashSet[string]]::new($nameComparer)
    foreach ($candidateId in @($accountId, [string](Get-CloudTransferFieldValue $destinationAccount 'Id'))) {
        if ([string]::IsNullOrWhiteSpace($candidateId) -or $candidateId -match '[\\/]' -or $candidateId -in @('.', '..')) { continue }
        [void]$accountNames.Add($candidateId)
        [void]$accountNames.Add("${providerId}_$candidateId")
    }
    if (-not $accountId) { [void]$accountNames.Add($providerId) }

    $separator = [System.IO.Path]::DirectorySeparatorChar
    $basePrefix = $normalizedBase.TrimEnd('\', '/') + $separator
    if (-not $normalizedSource.StartsWith($basePrefix, $pathComparison)) {
        $Job['StagedCleanupStatus'] = 'Pending: staged source is outside the account cache'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged path is outside the configured cache directory.' }
    }

    $relativeToBase = $normalizedSource.Substring($basePrefix.Length)
    $segments = @($relativeToBase -split '[\\/]' | Where-Object { $_ -ne '' })
    if ($segments.Count -lt 3 -or -not $accountNames.Contains([string]$segments[0]) -or
        -not [string]::Equals([string]$segments[1], 'vfs', $pathComparison)) {
        $Job['StagedCleanupStatus'] = 'Pending: staged source is outside the account VFS cache'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = "The staged path does not match this account's VFS cache namespace." }
    }

    $accountRoot = Join-Path $normalizedBase ([string]$segments[0])
    $vfsRoot = Join-Path $accountRoot 'vfs'
    $expectedSource = $vfsRoot
    for ($segmentIndex = 2; $segmentIndex -lt $segments.Count; $segmentIndex++) {
        $expectedSource = Join-Path $expectedSource ([string]$segments[$segmentIndex])
    }
    $expectedSource = ConvertTo-NormalizedFullPath -Path $expectedSource
    if (-not [string]::Equals($expectedSource, $normalizedSource, $pathComparison)) {
        $Job['StagedCleanupStatus'] = 'Pending: staged path normalization failed'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged path could not be validated against its account root.' }
    }

    $metaRoot = ConvertTo-NormalizedFullPath -Path (Join-Path $accountRoot 'vfsMeta')
    $metaPath = $metaRoot
    for ($segmentIndex = 2; $segmentIndex -lt $segments.Count; $segmentIndex++) {
        $metaPath = Join-Path $metaPath ([string]$segments[$segmentIndex])
    }
    $metaPath = ConvertTo-NormalizedFullPath -Path $metaPath
    $metaRootPrefix = $metaRoot.TrimEnd('\', '/') + $separator
    if (-not $metaPath.StartsWith($metaRootPrefix, $pathComparison)) {
        $Job['StagedCleanupStatus'] = 'Pending: staged metadata is outside the account cache'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The paired metadata path is outside the configured account cache.' }
    }

    # Never remove data from the VFS root owned by a currently mounted rclone
    # process. Orphan recovery should normally point elsewhere; this is a second
    # guard for stale or manually edited durable queue records.
    $ownership = Get-CloudTransferVfsOwnershipState -Account $destinationAccount -AccountId $accountId
    if (-not $ownership.Known) {
        $Job['StagedCleanupStatus'] = 'Pending: active mount cache ownership is unknown'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The current mount cache root could not be verified safely.' }
    }
    $normalizedActiveRoot = [string]$ownership.Root
    if ($normalizedActiveRoot) {
        $activePrefix = $normalizedActiveRoot.TrimEnd('\', '/') + $separator
        if ([string]::Equals($normalizedSource, $normalizedActiveRoot, $pathComparison) -or $normalizedSource.StartsWith($activePrefix, $pathComparison)) {
            $Job['StagedCleanupStatus'] = 'Pending: source belongs to an active mount'
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged source belongs to the currently mounted rclone cache.' }
        }
    }

    # Inspect every existing ancestor through the cache root and both paired file
    # paths so symlinks/junctions cannot redirect a deletion outside this account.
    foreach ($boundary in @($normalizedBase, $accountRoot, $vfsRoot, $normalizedSource, $metaRoot, $metaPath)) {
        if (Test-CloudTransferPathContainsReparsePoint -Path $boundary) {
            $Job['StagedCleanupStatus'] = 'Pending: reparse-point path is protected'
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'A managed cache path or one of its ancestors is a reparse point or could not be inspected.' }
        }
    }

    # The exact source revision must still be the one the durable job uploaded.
    $expectedSize = [int64](Get-CloudTransferFieldValue $Job 'FileSizeBytes')
    $expectedWriteRaw = [string](Get-CloudTransferFieldValue $Job 'StagedSourceLastWriteUtc')
    $expectedSha256 = [string](Get-CloudTransferFieldValue $Job 'StagedSourceSha256')
    $expectedMetadataSha256 = [string](Get-CloudTransferFieldValue $Job 'StagedMetadataSha256')
    if ($expectedSha256 -notmatch '^[A-Fa-f0-9]{64}$') {
        $Job['StagedCleanupStatus'] = 'Pending: staged content fingerprint is unavailable'
        return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged source has no durable SHA-256 fingerprint; it was preserved.' }
    }
    $bytesRemoved = 0L
    $sourceExistedAtStart = Test-Path -LiteralPath $normalizedSource -PathType Leaf
    $sourceStream = $null
    $metaStream = $null
    $metadataHashAtOpen = ''
    if ($sourceExistedAtStart) {
        try {
            # Open without write/delete sharing so the checked file object cannot be
            # replaced or modified before handle-based deletion on Windows.
            $sourceStream = Open-CacheFileExclusiveRead -Path $normalizedSource
            $sourceInfo = Get-Item -LiteralPath $normalizedSource -Force -ErrorAction Stop
        } catch {
            if ($sourceStream) { $sourceStream.Dispose(); $sourceStream = $null }
            $Job['StagedCleanupStatus'] = 'Pending: staged source could not be read'
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged source could not be read safely.' }
        }
        if (($sourceInfo.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
            (Test-CloudTransferPathContainsReparsePoint -Path $normalizedSource)) {
            $sourceStream.Dispose()
            $Job['StagedCleanupStatus'] = 'Pending: staged source is a reparse point'
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged source is a reparse point.' }
        }
        if ($sourceInfo.Length -ne $expectedSize -or $sourceStream.Length -ne $expectedSize) {
            # The uploaded revision no longer occupies this path. Preserve the newer
            # bytes; startup reconciliation can enqueue that new revision separately.
            $sourceStream.Dispose()
            $Job['StagedCleanupStatus'] = 'Preserved: staged revision changed'
            return @{ Success = $true; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'A newer staged revision was preserved for a separate transfer.' }
        }
        $expectedWrite = [DateTime]::MinValue
        if (-not [DateTime]::TryParse($expectedWriteRaw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$expectedWrite)) {
            $sourceStream.Dispose()
            $Job['StagedCleanupStatus'] = 'Pending: staged revision timestamp is missing'
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The queued staged revision has no valid timestamp.' }
        }
        if ($expectedWrite.Kind -ne [DateTimeKind]::Utc) { $expectedWrite = $expectedWrite.ToUniversalTime() }
        if ($sourceInfo.LastWriteTimeUtc.Ticks -ne $expectedWrite.Ticks) {
            $sourceStream.Dispose()
            $Job['StagedCleanupStatus'] = 'Preserved: staged revision changed'
            return @{ Success = $true; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'A newer staged revision was preserved for a separate transfer.' }
        }

        $actualSha256 = Get-CacheStreamSha256 -Stream $sourceStream
        if (-not [string]::Equals($actualSha256, $expectedSha256, [System.StringComparison]::OrdinalIgnoreCase)) {
            $sourceStream.Dispose()
            $Job['StagedCleanupStatus'] = 'Preserved: staged revision changed'
            return @{ Success = $true; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged content no longer matches the SHA-256 fingerprint recorded before confirmation.' }
        }

        try {
            if ((Test-CloudTransferPathContainsReparsePoint -Path $normalizedSource) -or (Test-CloudTransferPathContainsReparsePoint -Path $normalizedBase)) {
                $Job['StagedCleanupStatus'] = 'Pending: reparse-point path is protected'
                return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'A cache path changed to a reparse point before deletion.' }
            }
            $finalOwnership = Get-CloudTransferVfsOwnershipState -Account $destinationAccount -AccountId $accountId
            if (-not $finalOwnership.Known) {
                $Job['StagedCleanupStatus'] = 'Pending: active mount cache ownership is unknown'
                return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'Mount ownership changed or became unknown before staged cleanup.' }
            }
            $finalActiveRoot = [string]$finalOwnership.Root
            if ($finalActiveRoot) {
                $finalActivePrefix = $finalActiveRoot.TrimEnd('\', '/') + $separator
                if ([string]::Equals($normalizedSource, $finalActiveRoot, $pathComparison) -or $normalizedSource.StartsWith($finalActivePrefix, $pathComparison)) {
                    $Job['StagedCleanupStatus'] = 'Pending: source belongs to an active mount'
                    return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged source became owned by an active mount before cleanup.' }
                }
            }

            # Lock and fingerprint the paired metadata before removing the data. The
            # same handle is retained through deletion so a new/dirty sidecar cannot
            # appear in the old data-delete -> metadata-open gap.
            if (Test-Path -LiteralPath $metaPath -PathType Leaf) {
                $metaStream = Open-CacheFileExclusiveRead -Path $metaPath
                if (Test-CloudTransferPathContainsReparsePoint -Path $metaPath) {
                    throw 'The staged metadata path is a reparse point.'
                }
                $metadataHashAtOpen = Get-CacheStreamSha256 -Stream $metaStream
                if ($expectedMetadataSha256 -and ($expectedMetadataSha256 -eq 'ABSENT' -or
                    -not [string]::Equals($metadataHashAtOpen, $expectedMetadataSha256, [System.StringComparison]::OrdinalIgnoreCase))) {
                    $metaStream.Dispose()
                    $metaStream = $null
                    $Job['StagedCleanupStatus'] = 'Pending: staged metadata changed'
                    return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The paired metadata changed since cleanup was checkpointed; both files were preserved.' }
                }
                $Job['StagedMetadataSha256'] = $metadataHashAtOpen
                $expectedMetadataSha256 = $metadataHashAtOpen
                Save-CloudTransferStagedCleanupCheckpointIfQueued -Job $Job
            } elseif ($expectedMetadataSha256 -and $expectedMetadataSha256 -ne 'ABSENT') {
                # A prior durable cleanup attempt recorded a paired sidecar
                # fingerprint. If that sidecar is now missing while the staged
                # data still exists, do not infer that it was safely removed;
                # preserve the data until the exact metadata revision can be
                # verified again.
                $Job['StagedCleanupStatus'] = 'Pending: staged metadata is missing'
                return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The paired metadata recorded by an earlier cleanup checkpoint is missing; the staged data was preserved.' }
            } elseif (-not $expectedMetadataSha256) {
                # Persist an explicit absence marker. If a sidecar appears after this
                # point, it is a new revision and must not be removed by this job.
                $Job['StagedMetadataSha256'] = 'ABSENT'
                $expectedMetadataSha256 = 'ABSENT'
                Save-CloudTransferStagedCleanupCheckpointIfQueued -Job $Job
            }

            $bytesRemoved = [int64]$sourceInfo.Length
            Remove-CacheFileByExclusiveHandle -Path $normalizedSource -Stream $sourceStream -ExpectedSha256 $expectedSha256
        } catch {
            if ($metaStream) { $metaStream.Dispose(); $metaStream = $null }
            $removalExceptionType = if ($_.Exception) { $_.Exception.GetType().Name } else { 'UnknownException' }
            if ([string]$Job['StagedCleanupStatus'] -eq 'Pending: staged metadata changed') {
                return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The paired metadata changed and the staged data was preserved.' }
            }
            $Job['StagedCleanupStatus'] = "Pending: staged source removal failed ($removalExceptionType)"
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = "The staged source could not be removed ($removalExceptionType)." }
        } finally {
            if ($sourceStream) { $sourceStream.Dispose(); $sourceStream = $null }
        }
    }

    # A new revision may have appeared at the same logical path after the old
    # source was removed. Preserve its metadata rather than deleting by pathname.
    if (Test-Path -LiteralPath $normalizedSource -PathType Leaf) {
        $Job['StagedCleanupStatus'] = 'Preserved: staged revision changed'
        return @{ Success = $true; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'A newer staged revision appeared during cleanup and was preserved.' }
    }

    if (-not $sourceExistedAtStart -and -not $expectedMetadataSha256 -and
        (Test-Path -LiteralPath $metaPath -PathType Leaf)) {
        # Legacy jobs may predate durable metadata fingerprints. With the payload
        # already absent there is no evidence tying the current sidecar to the
        # remotely confirmed revision, so keep it instead of adopting its hash.
        $Job['StagedCleanupStatus'] = 'Preserved: unverified staged metadata'
        return @{ Success = $true; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = 0L; Reason = 'The staged payload is already missing and its sidecar has no durable fingerprint; the unverified metadata was preserved.' }
    }

    if (Test-Path -LiteralPath $metaPath -PathType Leaf) {
        try {
            if (-not $metaStream) {
                if ($sourceExistedAtStart -or $expectedMetadataSha256 -eq 'ABSENT') {
                    $Job['StagedCleanupStatus'] = 'Pending: new staged metadata appeared during cleanup'
                    return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'A paired metadata file appeared after its data revision was checked; the new metadata was preserved.' }
                }
                $metaStream = Open-CacheFileExclusiveRead -Path $metaPath
                $metadataHashAtOpen = Get-CacheStreamSha256 -Stream $metaStream
                if ($expectedMetadataSha256 -and $expectedMetadataSha256 -ne 'ABSENT' -and
                    -not [string]::Equals($metadataHashAtOpen, $expectedMetadataSha256, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $metaStream.Dispose()
                    $metaStream = $null
                    $Job['StagedCleanupStatus'] = 'Pending: staged metadata changed'
                    return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'The paired metadata differs from the cleanup checkpoint and was preserved.' }
                }
                if (-not $expectedMetadataSha256) {
                    $expectedMetadataSha256 = $metadataHashAtOpen
                    $Job['StagedMetadataSha256'] = $metadataHashAtOpen
                    Save-CloudTransferStagedCleanupCheckpointIfQueued -Job $Job
                }
            }
        } catch {
            if ($metaStream) { $metaStream.Dispose(); $metaStream = $null }
        }
        if (-not $metaStream -or (Test-CloudTransferPathContainsReparsePoint -Path $metaPath)) {
            if ($metaStream) { $metaStream.Dispose(); $metaStream = $null }
            $Job['StagedCleanupStatus'] = 'Pending: staged metadata is in use'
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'The staged data is gone but its metadata is in use or its path is redirected.' }
        }
        try {
            $metadataHashBeforeRemoval = Get-CacheStreamSha256 -Stream $metaStream
            if ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) {
                # Unix permits unlink/replace while a file is open. Re-read the
                # pathname itself as well as the held inode before unlinking it.
                $metadataPathHash = Get-CachePathSha256 -Path $metaPath
                if (-not [string]::Equals($metadataPathHash, $metadataHashBeforeRemoval, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $Job['StagedCleanupStatus'] = 'Pending: staged metadata changed'
                    return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'The metadata path now refers to a different revision; that metadata was preserved.' }
                }
            }
            if ($expectedMetadataSha256 -eq 'ABSENT' -or
                -not [string]::Equals($metadataHashBeforeRemoval, $expectedMetadataSha256, [System.StringComparison]::OrdinalIgnoreCase)) {
                $Job['StagedCleanupStatus'] = 'Pending: staged metadata changed'
                return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'The paired metadata changed during staged cleanup and was preserved.' }
            }
            if (Test-Path -LiteralPath $normalizedSource -PathType Leaf) {
                $Job['StagedCleanupStatus'] = 'Preserved: staged revision changed'
                return @{ Success = $true; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'A newer staged revision appeared before metadata removal.' }
            }
            if ((Test-CloudTransferPathContainsReparsePoint -Path $metaPath) -or (Test-CloudTransferPathContainsReparsePoint -Path $normalizedBase)) {
                $Job['StagedCleanupStatus'] = 'Pending: reparse-point path is protected'
                return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = 'A cache metadata path changed to a reparse point before deletion.' }
            }
            Remove-CacheFileByExclusiveHandle -Path $metaPath -Stream $metaStream -ExpectedSha256 $expectedMetadataSha256
        } catch {
            $metadataRemovalExceptionType = if ($_.Exception) { $_.Exception.GetType().Name } else { 'UnknownException' }
            $Job['StagedCleanupStatus'] = "Pending: staged metadata removal failed ($metadataRemovalExceptionType)"
            return @{ Success = $false; Status = [string]$Job['StagedCleanupStatus']; BytesRemoved = $bytesRemoved; Reason = "The staged data is gone but its metadata could not be removed ($metadataRemovalExceptionType)." }
        } finally {
            if ($metaStream) { $metaStream.Dispose(); $metaStream = $null }
        }
    } elseif ($metaStream) {
        $metaStream.Dispose()
        $metaStream = $null
    }

    $finalStatus = if ($bytesRemoved -gt 0 -or -not (Test-Path -LiteralPath $normalizedSource -PathType Leaf)) { 'Removed' } else { 'Already missing' }
    $Job['StagedCleanupStatus'] = $finalStatus
    return @{ Success = $true; Status = $finalStatus; BytesRemoved = $bytesRemoved; Reason = 'The remotely confirmed staged revision and its metadata were removed.' }
}

function Register-ConfirmedStagedCleanupCheckpoint {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [Parameter(Mandatory = $true)][string]$AccountId,
        [Parameter(Mandatory = $true)][string]$ProviderId,
        [Parameter(Mandatory = $true)][int64]$Length,
        [Parameter(Mandatory = $true)][string]$LastWriteUtc,
        [Parameter(Mandatory = $true)][object]$DestinationAccount,
        [string]$BatchId = ''
    )

    $normalizedAccountId = Get-CloudTransferAccountKey -AccountId $AccountId -ProviderId $ProviderId
    if (-not $normalizedAccountId) { $normalizedAccountId = $AccountId }
    $normalizedRelative = Normalize-CloudPath -Path $RelativePath
    $destinationDir = if ($normalizedRelative.Contains('/')) { $normalizedRelative.Substring(0, $normalizedRelative.LastIndexOf('/')) } else { '' }
    $job = Add-CloudTransferQueueItem `
        -SourceAccount @{ Id = 'local'; ProviderId = 'local'; Label = 'Local staging cache' } `
        -SourcePath $Path `
        -DestinationAccount $DestinationAccount `
        -DestinationPath $destinationDir `
        -ConflictAction 'Overwrite' `
        -FileSizeBytes $Length `
        -BatchId $BatchId `
        -RelativePath $normalizedRelative `
        -SourceLastWriteUtc $LastWriteUtc `
        -OperationType 'Upload' `
        -Origin 'ConfirmedStagedCleanup' `
        -SkipPersist

    if ($null -eq $job) {
        $identity = Get-CloudTransferStagedIdentity -AccountId $AccountId -ProviderId $ProviderId -RelativePath $normalizedRelative
        foreach ($existing in @($script:CloudTransferQueue)) {
            $existingPath = [string](Get-CloudTransferFieldValue $existing 'DestinationFilePath')
            if (-not $existingPath) { $existingPath = [string](Get-CloudTransferFieldValue $existing 'RelativePath') }
            $existingIdentity = Get-CloudTransferStagedIdentity -AccountId ([string](Get-CloudTransferFieldValue $existing 'AccountId')) -ProviderId ([string](Get-CloudTransferFieldValue $existing 'ProviderId')) -RelativePath $existingPath
            if ($existingIdentity -eq $identity) { $job = $existing; break }
        }
    }
    if ($null -eq $job) { return $null }

    # The remote provider already confirmed this exact path and size. This checkpoint
    # is terminal by design: it exists solely to retry safe local cleanup after a lock,
    # restart, or transient filesystem failure, never to enqueue the cloud upload again.
    $job['StagedSourcePath'] = $Path
    $job['StagedSourceLastWriteUtc'] = $LastWriteUtc
    $checkpointStream = $null
    try {
        $checkpointStream = Open-CacheFileExclusiveRead -Path $Path
        $job['StagedSourceSha256'] = Get-CacheStreamSha256 -Stream $checkpointStream
    } catch {
        $job['RecoveredFromVfsCache'] = $true
        $job['StagedCleanupStatus'] = 'Pending: staged content fingerprint is unavailable'
        $job['Status'] = 'Completed and remotely confirmed'
        $job['CompletedUtc'] = [DateTime]::UtcNow
        $job['WorkerPid'] = 0
        $job['WorkerLeaseUtc'] = $null
        return $job
    } finally {
        if ($checkpointStream) { $checkpointStream.Dispose() }
    }
    $job['RecoveredFromVfsCache'] = $true
    $job['StagedCleanupStatus'] = 'Pending'
    $job['Status'] = 'Completed and remotely confirmed'
    $job['CompletedUtc'] = [DateTime]::UtcNow
    $job['WorkerPid'] = 0
    $job['WorkerLeaseUtc'] = $null
    return $job
}

function Import-StagedVfsFilesToTransferQueue {
    <#
    .SYNOPSIS
    Adopts dirty rclone VFS staged files that live outside the live cache root.

    rclone resolves its upload queue once when the mount starts, so a staged file
    left in a superseded cache root (for example after the cache root name changes)
    is never transmitted by the running process. This function turns each such file
    into a durable transfer job that the application uploads and verifies itself,
     without copying or moving the staged source. The source is removed only after
     live remote confirmation and exact staged-revision checks.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [object[]]$StagedFiles = @(),

        [Parameter(Mandatory = $false)]
        [object[]]$Accounts = @(),

        [Parameter(Mandatory = $false)]
        [string]$BatchName = 'Recovered staged uploads',

        [Parameter(Mandatory = $false)]
        [int]$MaxFilesPerPass = 250,

        [Parameter(Mandatory = $false)]
        [switch]$DeferRemotePreflight
    )

    $result = [ordered]@{
        AdoptedCount       = 0
        AdoptedBytes       = 0L
        AlreadyQueuedCount = 0
        AlreadySettledCount = 0
        SupersededCount    = 0
        SkippedCount       = 0
        FailedCount        = 0
        BatchId            = ''
        JobIds             = @()
    }

    if ($null -eq $StagedFiles -or @($StagedFiles).Count -eq 0) { return $result }
    if ($script:TransferQueueStateUnavailable) { return $result }
    if ($MaxFilesPerPass -le 0) { return $result }

    $readField = {
        param($Item, [string]$Name)
        if ($null -eq $Item) { return $null }
        if ($Item -is [System.Collections.IDictionary]) {
            if ($Item.Contains($Name)) { return $Item[$Name] }
            return $null
        }
        $prop = $Item.PSObject.Properties[$Name]
        if ($prop) { return $prop.Value }
        return $null
    }

    $accountIndex = @{}
    foreach ($account in @($Accounts)) {
        $accountId = [string](& $readField $account 'Id')
        if (-not [string]::IsNullOrEmpty($accountId)) {
            $accountProvider = [string](& $readField $account 'ProviderId')
            $accountKey = Get-CloudTransferAccountKey -AccountId $accountId -ProviderId $accountProvider
            if ($accountKey) { $accountIndex[$accountKey] = $account }
        }
    }

    $coveredIdentities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $activeIdentityJobs = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    $settledRevisions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    # Durable settlements survive the completed list being cleared.
    foreach ($ledgerEntry in $script:CloudTransferSettledStaged.GetEnumerator()) {
        $settledRevisions[$ledgerEntry.Key] = [pscustomobject]@{
            Size         = [int64]$ledgerEntry.Value.Size
            LastWriteUtc = [string]$ledgerEntry.Value.LastWriteUtc
        }
    }
    foreach ($job in @($script:CloudTransferQueue)) {
        if ($null -eq $job) { continue }
        $jobStatus = [string](& $readField $job 'Status')
        $jobAccount = [string](& $readField $job 'AccountId')
        $jobProvider = [string](& $readField $job 'ProviderId')
        $jobPath = [string](& $readField $job 'DestinationFilePath')
        if ([string]::IsNullOrEmpty($jobPath)) { $jobPath = [string](& $readField $job 'RelativePath') }
        if ([string]::IsNullOrEmpty($jobPath) -or [string]::IsNullOrEmpty($jobAccount)) { continue }

        $identity = Get-CloudTransferStagedIdentity -AccountId $jobAccount -ProviderId $jobProvider -RelativePath $jobPath
        if ($jobStatus -eq 'Completed and remotely confirmed') {
            $settledRevisions[$identity] = [pscustomobject]@{
                Size         = [int64](& $readField $job 'FileSizeBytes')
                LastWriteUtc = [string](& $readField $job 'StagedSourceLastWriteUtc')
            }
        } elseif ($jobStatus -in @('Cancelled', 'Superseded', 'Failed') -or $jobStatus -match '^Needs attention') {
            # A terminal job is never revived implicitly. It stays visible until the
            # user retries it or the staged revision changes.
            [void]$coveredIdentities.Add($identity)
        } else {
            $activeIdentityJobs[$identity] = $job
        }
    }

    $batchId = 'recovery_' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $activeBatchName = if ([string]::IsNullOrWhiteSpace($BatchName) -or $BatchName -eq 'Recovered staged uploads') {
        "Recovered staged uploads ($([DateTime]::Now.ToString('yyyy-MM-dd HH:mm')))"
    } else {
        $BatchName
    }
    $localSourceAccount = @{ Id = 'local'; ProviderId = 'local'; Label = 'Local staging cache' }
    $adoptedJobs = [System.Collections.Generic.List[object]]::new()
    $cleanupCheckpointJobs = [System.Collections.Generic.List[object]]::new()
    $supersededJobs = [System.Collections.Generic.List[object]]::new()

    $processedFileCount = 0
    $totalStagedFileCount = @($StagedFiles).Count
    foreach ($file in @($StagedFiles)) {
        $processedFileCount++
        if (($processedFileCount % 25) -eq 0) {
            Write-Verbose "Processed $processedFileCount of $totalStagedFileCount staged cache entries."
        }
        if ($result.AdoptedCount -ge $MaxFilesPerPass) { break }
        if ($null -eq $file) { continue }

        $path = [string](& $readField $file 'Path')
        $relativePath = [string](& $readField $file 'RelativePath')
        $accountId = [string](& $readField $file 'AccountId')
        $providerId = [string](& $readField $file 'ProviderId')
        $length = [int64](& $readField $file 'Length')
        $lastWriteRaw = & $readField $file 'LastWriteTimeUtc'
        $outsideActiveCache = [bool](& $readField $file 'IsOutsideActiveCache')
        $hasConflict = [bool](& $readField $file 'HasStagedPathConflict')
        $state = [string](& $readField $file 'State')

        if ([string]::IsNullOrEmpty($path) -or [string]::IsNullOrEmpty($relativePath) -or [string]::IsNullOrEmpty($accountId)) {
            $result.SkippedCount++
            continue
        }
        # Files inside the live cache root belong to rclone's own write-back queue.
        # Never race it with a second uploader. When the active root is unknown the
        # scanner reports them as inside, so this fails closed.
        if (-not $outsideActiveCache) { $result.SkippedCount++; continue }
        # The scanner tags orphan-root files with a review status to keep rclone's own
        # writer away from them; that specific status is the adoption case, not an
        # ambiguity. Any other "Needs review" reason (for example two dirty copies of
        # the same path) must still be skipped rather than guessed.
        $ambiguousReview = $state -match '^Needs review' -and $state -notmatch 'outside the active rclone cache root'
        if ($hasConflict -or $ambiguousReview) { $result.SkippedCount++; continue }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $result.FailedCount++; continue }

        try {
            $currentStagedFile = Get-Item -LiteralPath $path -Force -ErrorAction Stop
            if ([int64]$currentStagedFile.Length -ne $length) { $result.SkippedCount++; continue }
            if ($lastWriteRaw -is [DateTime] -and $currentStagedFile.LastWriteTimeUtc.Ticks -ne ([DateTime]$lastWriteRaw).ToUniversalTime().Ticks) {
                $result.SkippedCount++
                continue
            }
        } catch {
            $result.FailedCount++
            continue
        }

        $lastWriteUtc = ''
        if ($lastWriteRaw -is [DateTime]) {
            $lastWriteUtc = ([DateTime]$lastWriteRaw).ToUniversalTime().ToString('o')
        } elseif (-not [string]::IsNullOrWhiteSpace([string]$lastWriteRaw)) {
            $lastWriteUtc = [string]$lastWriteRaw
        }

        $accountLookupKey = Get-CloudTransferAccountKey -AccountId $accountId -ProviderId $providerId
        if (-not $accountLookupKey -or -not $accountIndex.ContainsKey($accountLookupKey)) {
            $result.SkippedCount++
            continue
        }
        $accountForFile = $accountIndex[$accountLookupKey]
        $identity = Get-CloudTransferStagedIdentity -AccountId $accountId -ProviderId $providerId -RelativePath $relativePath
        if ($coveredIdentities.Contains($identity)) { $result.AlreadyQueuedCount++; continue }
        if ($settledRevisions.ContainsKey($identity)) {
            $settled = $settledRevisions[$identity]
            if ([int64]$settled.Size -eq $length -and -not [string]::IsNullOrEmpty($settled.LastWriteUtc) -and $settled.LastWriteUtc -eq $lastWriteUtc) {
                $result.AlreadySettledCount++
                $checkpoint = Register-ConfirmedStagedCleanupCheckpoint -Path $path -RelativePath $relativePath -AccountId $accountId -ProviderId $providerId -Length $length -LastWriteUtc $lastWriteUtc -DestinationAccount $accountForFile -BatchId $batchId
                if ($checkpoint -and -not $cleanupCheckpointJobs.Contains($checkpoint)) { $cleanupCheckpointJobs.Add($checkpoint) }
                continue
            }
        }

        # Avoid provider round-trips for work already represented by the exact
        # durable staged revision. Production recovery defers remote inventory to
        # Process-CloudTransferQueue, which batches by destination folder.
        if ($activeIdentityJobs.ContainsKey($identity)) {
            $activeJob = $activeIdentityJobs[$identity]
            $activeStatus = [string](& $readField $activeJob 'Status')
            $activeSize = [int64](& $readField $activeJob 'FileSizeBytes')
            $activeWrite = [string](& $readField $activeJob 'StagedSourceLastWriteUtc')
            if ($activeSize -eq $length -and -not [string]::IsNullOrEmpty($activeWrite) -and $activeWrite -eq $lastWriteUtc) {
                $result.AlreadyQueuedCount++
                continue
            }
            if ($activeStatus -in @('Uploading', 'Staging', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')) {
                $result.SkippedCount++
                continue
            }
        }

        # Check durable deduplication ledger and remote cloud storage before adoption:
        # If the file is already confirmed in the cloud with identical relative path and size, skip re-adoption.
        if (-not $DeferRemotePreflight -and (Get-Command Test-RemoteCloudFileDeduplication -ErrorAction SilentlyContinue)) {
            try {
                $dedup = Test-RemoteCloudFileDeduplication `
                    -AccountId $accountId `
                    -ProviderId $providerId `
                    -RemotePath $relativePath `
                    -LocalSizeBytes $length `
                    -LocalFilePath $path `
                    -Account $accountForFile
                if ($dedup.IsPresent) {
                    $result.AlreadySettledCount++
                    $script:CloudTransferSettledStaged[$identity] = @{
                        Size         = $length
                        LastWriteUtc = $lastWriteUtc
                        ConfirmedUtc = [DateTime]::UtcNow.ToString('o')
                    }
                    $checkpoint = Register-ConfirmedStagedCleanupCheckpoint -Path $path -RelativePath $relativePath -AccountId $accountId -ProviderId $providerId -Length $length -LastWriteUtc $lastWriteUtc -DestinationAccount $accountForFile -BatchId $batchId
                    if ($checkpoint -and -not $cleanupCheckpointJobs.Contains($checkpoint)) { $cleanupCheckpointJobs.Add($checkpoint) }
                    continue
                }
            } catch { }
        } elseif (-not $DeferRemotePreflight -and (Get-Command Test-CloudDedupVerifiedFile -ErrorAction SilentlyContinue)) {
            try {
                if (Test-CloudDedupVerifiedFile -AccountId $accountId -RemotePath $relativePath -SizeBytes $length) {
                    $result.AlreadySettledCount++
                    $checkpoint = Register-ConfirmedStagedCleanupCheckpoint -Path $path -RelativePath $relativePath -AccountId $accountId -ProviderId $providerId -Length $length -LastWriteUtc $lastWriteUtc -DestinationAccount $accountForFile -BatchId $batchId
                    if ($checkpoint -and -not $cleanupCheckpointJobs.Contains($checkpoint)) { $cleanupCheckpointJobs.Add($checkpoint) }
                    continue
                }
            } catch { }
        }

        # One logical staged path has at most one non-terminal job. A newer staged
        # revision replaces an older queued job, but never interrupts bytes that are
        # already in flight.
        if ($activeIdentityJobs.ContainsKey($identity)) {
            $activeJob = $activeIdentityJobs[$identity]
            $activeStatus = [string](& $readField $activeJob 'Status')
            $activeSize = [int64](& $readField $activeJob 'FileSizeBytes')
            $activeWrite = [string](& $readField $activeJob 'StagedSourceLastWriteUtc')
            if ($activeSize -eq $length -and -not [string]::IsNullOrEmpty($activeWrite) -and $activeWrite -eq $lastWriteUtc) {
                $result.AlreadyQueuedCount++
                continue
            }
            if ($activeStatus -in @('Uploading', 'Staging', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')) {
                # Do not supersede a job that is transmitting or awaiting verification.
                # The next pass re-evaluates it once it reaches a terminal state.
                $result.SkippedCount++
                continue
            }
            $supersededJobs.Add([pscustomobject]@{
                Job             = $activeJob
                PreviousStatus  = $activeStatus
                PreviousError   = [string](& $readField $activeJob 'LastError')
                PreviousJobId   = [string](& $readField $activeJob 'JobId')
                PreviousCompletedUtc = & $readField $activeJob 'CompletedUtc'
            })
            $activeJob['Status'] = 'Superseded'
            $activeJob['CompletedUtc'] = [DateTime]::UtcNow
            $activeJob['WorkerPid'] = 0
            $activeJob['WorkerLeaseUtc'] = $null
            $activeJob['JobId'] = ''
            $activeJob['LastError'] = 'Superseded by a newer staged revision of the same file.'
            $result.SupersededCount++
            [void]$activeIdentityJobs.Remove($identity)
        }

        $normalizedRelative = Normalize-CloudPath -Path $relativePath
        $destinationDir = if ($normalizedRelative.Contains('/')) { $normalizedRelative.Substring(0, $normalizedRelative.LastIndexOf('/')) } else { '' }

        $destinationAccount = $accountForFile
        $normalizedAccountId = Get-CloudTransferAccountKey -AccountId $accountId -ProviderId $providerId
        if ($destinationAccount -isnot [System.Collections.IDictionary]) {
            $destinationAccount = ConvertTo-TransferAccountSnapshot -Account $destinationAccount
        }
        if (-not $destinationAccount.Contains('Id')) { $destinationAccount['Id'] = $accountId }
        if (-not $destinationAccount.Contains('ProviderId') -and $providerId) { $destinationAccount['ProviderId'] = $providerId }

        $stagedHashStream = $null
        try {
            $stagedHashStream = Open-CacheFileExclusiveRead -Path $path
            if ($stagedHashStream.Length -ne $length) { throw 'The staged file changed while being fingerprinted.' }
            $stagedSha256 = Get-CacheStreamSha256 -Stream $stagedHashStream
        } catch {
            if ($stagedHashStream) { $stagedHashStream.Dispose() }
            $result.FailedCount++
            continue
        } finally {
            if ($stagedHashStream) { $stagedHashStream.Dispose() }
        }

        try {
            $job = Add-CloudTransferQueueItem `
                -SourceAccount $localSourceAccount `
                -SourcePath $path `
                -DestinationAccount $destinationAccount `
                -DestinationPath $destinationDir `
                -ConflictAction 'Overwrite' `
                -MaxRetries 5 `
                -FileSizeBytes $length `
                -BatchId $batchId `
                -BatchName $activeBatchName `
                -RelativePath $normalizedRelative `
                -SourceLastWriteUtc $lastWriteUtc `
                -OperationType 'Upload' `
                -Origin 'StagedVfsAdoption' `
                -SkipPersist
            if ($null -eq $job) {
                # The durable queue already holds this exact logical transfer.
                $result.AlreadyQueuedCount++
                continue
            }
            $job['StagedSourcePath'] = $path
            $job['StagedSourceLastWriteUtc'] = $lastWriteUtc
            $job['StagedSourceSha256'] = $stagedSha256
            $job['StagedCleanupStatus'] = 'Pending'
            # The scheduler re-checks this revision before uploading, so a staged file
            # that changes while queued is reported instead of uploading stale bytes.
            $job['SourceLastWriteUtc'] = $lastWriteUtc
            $job['RecoveredFromVfsCache'] = $true
            $job['RecoveryBatchId'] = $batchId
            [void]$coveredIdentities.Add($identity)
            [void]$activeIdentityJobs.Remove($identity)
            $adoptedJobs.Add($job)
            $result.AdoptedCount++
            $result.AdoptedBytes += $length
        } catch {
            $result.FailedCount++
        }
    }

    if ($adoptedJobs.Count -gt 0 -or $cleanupCheckpointJobs.Count -gt 0 -or $supersededJobs.Count -gt 0) {
        try {
            Save-DurableTransferQueue | Out-Null
        } catch {
            foreach ($job in $adoptedJobs) { [void]$script:CloudTransferQueue.Remove($job) }
            foreach ($job in $cleanupCheckpointJobs) {
                # Existing terminal jobs are updated in place; do not remove those.
                if ($job['Origin'] -eq 'ConfirmedStagedCleanup') { [void]$script:CloudTransferQueue.Remove($job) }
            }
            foreach ($entry in $supersededJobs) {
                $entry.Job['Status'] = $entry.PreviousStatus
                $entry.Job['LastError'] = $entry.PreviousError
                $entry.Job['JobId'] = $entry.PreviousJobId
                $entry.Job['CompletedUtc'] = $entry.PreviousCompletedUtc
            }
            $result.AdoptedCount = 0
            $result.AdoptedBytes = 0L
            $result.SupersededCount = 0
            $result.FailedCount = @($StagedFiles).Count
            throw
        }
        $result.BatchId = $batchId
        $result.JobIds = @($adoptedJobs | ForEach-Object { [string]$_['JobId'] })
        if (Get-Command Write-NSCloudLog -ErrorAction SilentlyContinue) {
            try {
                Write-NSCloudLog -Severity 'Info' -Operation 'staged-upload-adoption' `
                    -Message "Adopted $($result.AdoptedCount) staged file(s) ($($result.AdoptedBytes) bytes); exact staged sources are eligible for cleanup only after remote confirmation."
            } catch { }
        }
    }

    return $result
}

function Get-CloudTransferPendingSummary {
    [CmdletBinding()]
    param(
        [object[]]$QueueItems = @(),
        [object[]]$StagedFiles = @(),
        [switch]$RequireSelectionForOrphanedStaging
    )

    $seenJobs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $stagedCovered = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $seenStaged = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    # Remotely confirmed revisions: a staged source whose exact size and write time
    # were already verified on the provider must not keep inflating the pending count.
    $settledRevisions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    # Durable settlements remain valid even after the completed jobs are cleared.
    foreach ($ledgerEntry in $script:CloudTransferSettledStaged.GetEnumerator()) {
        $settledRevisions[$ledgerEntry.Key] = [pscustomobject]@{
            Size         = [int64]$ledgerEntry.Value.Size
            LastWriteUtc = [string]$ledgerEntry.Value.LastWriteUtc
        }
    }
    $counts = [ordered]@{
        QueuedCount = 0
        StagingCount = 0
        UploadingCount = 0
        RetryingCount = 0
        AwaitingVerificationCount = 0
        StagedOnlyCount = 0
        FailedCount = 0
        CancelledCount = 0
        CompletedCount = 0
        UnknownCount = 0
        DuplicateJobCount = 0
        ConflictCount = 0
        NeedsReviewCount = 0
        UntrackedStagedCount = 0
        ReconciliationCount = 0
        SupersededCount = 0
        UploadCount = 0
        DownloadCount = 0
        CloudCopyCount = 0
    }

    $normalizeAccountKey = {
        param([string]$AccountId, [string]$ProviderId)
        $normalized = ([string]$AccountId).Trim().ToLowerInvariant()
        $provider = ([string]$ProviderId).Trim().ToLowerInvariant()
        if ($provider -and $normalized.StartsWith("$provider`_", [System.StringComparison]::OrdinalIgnoreCase)) {
            $normalized = $normalized.Substring($provider.Length + 1)
        }
        return $normalized
    }

    foreach ($item in $QueueItems) {
        if ($null -eq $item -or $item -isnot [System.Collections.IDictionary]) { continue }
        $status = if ($item.Contains('Status')) { [string]$item['Status'] } else { '' }
        $accountId = if ($item.Contains('AccountId')) { [string]$item['AccountId'] } else { '' }
        $providerId = if ($item.Contains('ProviderId')) { [string]$item['ProviderId'] } else { '' }
        if (-not $accountId -and $item.Contains('DestinationAccount') -and $item['DestinationAccount'] -is [System.Collections.IDictionary]) {
            if ($item['DestinationAccount'].Contains('Id')) { $accountId = [string]$item['DestinationAccount']['Id'] }
            if (-not $providerId -and $item['DestinationAccount'].Contains('ProviderId')) { $providerId = [string]$item['DestinationAccount']['ProviderId'] }
        }
        $logicalPath = if ($item.Contains('DestinationFilePath')) { [string]$item['DestinationFilePath'] } else { '' }
        if (-not $logicalPath -and $item.Contains('RelativePath')) { $logicalPath = [string]$item['RelativePath'] }
        $jobId = if ($item.Contains('JobId')) { [string]$item['JobId'] } elseif ($item.Contains('QueueId')) { [string]$item['QueueId'] } else { '' }
        $recordKey = if ($item.Contains('TransferKey') -and $item['TransferKey']) { "transfer|$($item['TransferKey'])" } elseif ($item.Contains('QueueId') -and $item['QueueId']) { "queue|$($item['QueueId'])" } elseif ($jobId) { "job|$jobId" } else { "unknown|$([Guid]::NewGuid().ToString('N'))" }
        $accountKey = & $normalizeAccountKey $accountId $providerId
        $pathKey = if ($accountKey -and $logicalPath) { "$accountKey|$($logicalPath.Replace('\','/').Trim('/'))" } else { '' }
        # A completed older revision must not hide a newer dirty VFS revision at the
        # same destination path. Other queue states already account for that path.
        if ($pathKey -and $status -ne 'Completed and remotely confirmed') { $stagedCovered.Add($pathKey) | Out-Null }
        if ($pathKey -and $status -eq 'Completed and remotely confirmed') {
            $settledRevisions[$pathKey] = [pscustomobject]@{
                Size         = if ($item.Contains('FileSizeBytes')) { [int64]$item['FileSizeBytes'] } else { -1L }
                LastWriteUtc = if ($item.Contains('StagedSourceLastWriteUtc')) { [string]$item['StagedSourceLastWriteUtc'] } else { '' }
            }
        }
        if (-not $seenJobs.Add($recordKey)) {
            $counts.DuplicateJobCount++
            continue
        }

        if ($item.Contains('HasStagedPathConflict') -and $item['HasStagedPathConflict']) {
            $counts.ConflictCount++
            $counts.NeedsReviewCount++
        }

        $jobOperation = Get-CloudTransferJobOperation -Job $item
        $operationType = if ($jobOperation.IsValid) { [string]$jobOperation.OperationType } else { [string](Get-CloudTransferFieldValue $item 'OperationType') }
        switch ($operationType) {
            'Upload' { $counts.UploadCount++ }
            'Download' { $counts.DownloadCount++ }
            'CloudCopy' { $counts.CloudCopyCount++ }
        }

        # An unresolved record is preserved and surfaced for reconciliation; it is
        # not pending work and must not inflate the active count.
        if ($status -eq 'Needs reconciliation: operation unresolved' -or [string](Get-CloudTransferFieldValue $item 'ReconciliationStatus') -eq 'Required') {
            $counts.ReconciliationCount++
            $counts.NeedsReviewCount++
            continue
        }

        switch -Regex ($status) {
            '^Completed and remotely confirmed$' { $counts.CompletedCount++; break }
            '^Cancelled$' { $counts.CancelledCount++; break }
            '^Superseded$' { $counts.SupersededCount++; break }
            '^Failed$|^Needs attention' { $counts.FailedCount++; break }
            '^Queued$' { $counts.QueuedCount++; break }
            '^Staging$|^Staged$' { $counts.StagingCount++; break }
            '^Uploading$' { $counts.UploadingCount++; break }
            '^Waiting for network/provider$' { $counts.RetryingCount++; break }
            '^Upload pending remote confirmation$|^Awaiting remote confirmation$|^Verifying remote file$' { $counts.AwaitingVerificationCount++; break }
            default { $counts.UnknownCount++; break }
        }
    }

    foreach ($item in $StagedFiles) {
        if ($null -eq $item) { continue }
        if ($item -is [System.Collections.ICollection] -and $item -isnot [string] -and $item -isnot [System.Collections.IDictionary]) {
            if ($item.Count -eq 0) { continue }
        }
        $accountId = ''
        $logicalPath = ''
        $path = ''
        $providerId = ''
        $stagedBytes = -1L
        $stagedWriteRaw = $null
        if ($item -is [System.Collections.IDictionary]) {
            if ($item.Contains('AccountId')) { $accountId = [string]$item['AccountId'] }
            if ($item.Contains('ProviderId')) { $providerId = [string]$item['ProviderId'] }
            if ($item.Contains('RelativePath')) { $logicalPath = [string]$item['RelativePath'] }
            if ($item.Contains('Path')) { $path = [string]$item['Path'] }
            if ($item.Contains('Length')) { $stagedBytes = [int64]$item['Length'] }
            if ($item.Contains('LastWriteTimeUtc')) { $stagedWriteRaw = $item['LastWriteTimeUtc'] }
        } else {
            if ($item.PSObject.Properties['AccountId']) { $accountId = [string]$item.AccountId }
            if ($item.PSObject.Properties['ProviderId']) { $providerId = [string]$item.ProviderId }
            if ($item.PSObject.Properties['RelativePath']) { $logicalPath = [string]$item.RelativePath }
            if ($item.PSObject.Properties['Path']) { $path = [string]$item.Path }
            if ($item.PSObject.Properties['Length']) { $stagedBytes = [int64]$item.Length }
            if ($item.PSObject.Properties['LastWriteTimeUtc']) { $stagedWriteRaw = $item.LastWriteTimeUtc }
        }
        if (-not $accountId -or -not $logicalPath) {
            if (-not $path -and -not $logicalPath) { continue }
            # Do not merge records when account/path identity is incomplete.
            $normalizedLocalPath = if ([Environment]::OSVersion.Platform -eq [System.PlatformID]::Unix) { $path } else { $path.ToUpperInvariant() }
            $identity = if ($path) { "staged|$normalizedLocalPath" } else { "staged|$([Guid]::NewGuid().ToString('N'))" }
        } else {
            $accountKey = & $normalizeAccountKey $accountId $providerId
            $identity = "$accountKey|$($logicalPath.Replace('\','/').Trim('/'))"
        }
        if ($stagedCovered.Contains($identity)) { continue }
        if ($settledRevisions.ContainsKey($identity)) {
            $settled = $settledRevisions[$identity]
            $stagedWrite = if ($stagedWriteRaw -is [DateTime]) { ([DateTime]$stagedWriteRaw).ToUniversalTime().ToString('o') } else { [string]$stagedWriteRaw }
            if ([int64]$settled.Size -eq $stagedBytes -and -not [string]::IsNullOrEmpty($settled.LastWriteUtc) -and $settled.LastWriteUtc -eq $stagedWrite) {
                # This exact staged revision is already confirmed on the provider.
                continue
            }
        }
        if ($seenStaged.Add($identity)) {
            $isOutsideActiveCache = [bool](Get-CloudTransferFieldValue $item 'IsOutsideActiveCache')
            if ($RequireSelectionForOrphanedStaging -and $isOutsideActiveCache) {
                $counts.UntrackedStagedCount++
                $counts.NeedsReviewCount++
                continue
            }
            $counts.StagedOnlyCount++
            $hasConflict = if ($item -is [System.Collections.IDictionary]) { $item.Contains('HasStagedPathConflict') -and [bool]$item['HasStagedPathConflict'] } elseif ($item.PSObject.Properties['HasStagedPathConflict']) { [bool]$item.HasStagedPathConflict } else { $false }
            $state = if ($item -is [System.Collections.IDictionary] -and $item.Contains('State')) { [string]$item['State'] } elseif ($item.PSObject.Properties['State']) { [string]$item.State } else { '' }
            if ($hasConflict) { $counts.ConflictCount++ }
            if ($hasConflict -or $state -match '^Needs review') { $counts.NeedsReviewCount++ }
        }
    }

    $counts.PendingCount = [int]$counts.QueuedCount + [int]$counts.StagingCount + [int]$counts.UploadingCount +
        [int]$counts.RetryingCount + [int]$counts.AwaitingVerificationCount + [int]$counts.StagedOnlyCount + [int]$counts.UnknownCount
    $counts.TotalTrackedCount = [int]$counts.PendingCount + [int]$counts.FailedCount + [int]$counts.CancelledCount +
        [int]$counts.CompletedCount + [int]$counts.ReconciliationCount + [int]$counts.SupersededCount
    return $counts
}

function Get-CloudTransferQueue {
    [CmdletBinding()]
    param()

    $copy = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($item in @($script:CloudTransferQueue)) {
        $copy.Add([hashtable]$item.Clone())
    }
    return ,@($copy.ToArray())
}

function Get-CloudTransferInventoryCacheKey {
    [CmdletBinding()]
    param(
        [string]$AccountId = '',
        [string]$ProviderId = '',
        [string]$FolderPath = ''
    )

    $accountKey = Get-CloudTransferAccountKey -AccountId $AccountId -ProviderId $ProviderId
    $providerKey = ([string]$ProviderId).Trim().ToLowerInvariant()
    $folderKey = (Normalize-CloudPath -Path $FolderPath).Trim('/')
    return "$accountKey`0$providerKey`0$folderKey"
}

function Get-CloudTransferQueueItemRevisionKey {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Job)

    $identity = [ordered]@{
        QueueId = [string](Get-CloudTransferFieldValue $Job 'QueueId')
        OperationType = [string](Get-CloudTransferFieldValue $Job 'OperationType')
        SourceProvider = ([string](Get-CloudTransferFieldValue $Job 'SourceProvider')).ToLowerInvariant()
        DestinationProvider = ([string](Get-CloudTransferFieldValue $Job 'DestinationProvider')).ToLowerInvariant()
        SourceAccountId = ([string](Get-CloudTransferFieldValue $Job 'SourceAccountId')).ToLowerInvariant()
        DestinationAccountId = ([string](Get-CloudTransferFieldValue $Job 'DestinationAccountId')).ToLowerInvariant()
        SourcePath = [string](Get-CloudTransferFieldValue $Job 'SourcePath')
        DestinationPath = [string](Get-CloudTransferFieldValue $Job 'DestinationFilePath')
        FileSizeBytes = [int64](Get-CloudTransferFieldValue $Job 'FileSizeBytes')
        SourceLastWriteUtc = [string](Get-CloudTransferFieldValue $Job 'SourceLastWriteUtc')
    }
    $payload = ConvertTo-Json -InputObject $identity -Compress -Depth 4
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($payload))).TrimEnd('=')
    } finally { $sha.Dispose() }
}

function Process-CloudTransferQueue {
    [CmdletBinding()]
    param(
        [int]$MaxConcurrent = 4,
        [string]$GlobalBandwidthLimit = '',
        [object]$PreflightInventoryCache = $null,
        [object]$RemoteVerificationResults = $null,
        [switch]$RequireCachedRemoteChecks,
        [switch]$DeferStagedCleanup
    )

    if ($script:TransferQueueStateUnavailable) {
        return (Get-CloudTransferQueue)
    }

    # Authoritative Single Scheduler Coordination via Named Mutex
    $mutexName = 'Global\NSCloudDrive_TransferScheduler_Mutex'
    $schedulerMutex = $null
    $hasMutexLock = $false
    try {
        $schedulerMutex = [System.Threading.Mutex]::new($false, $mutexName)
        $hasMutexLock = $schedulerMutex.WaitOne(0, $false)
    } catch [System.Threading.AbandonedMutexException] {
        $hasMutexLock = $true
    } catch {
        try {
            $schedulerMutex = [System.Threading.Mutex]::new($false, 'Local\NSCloudDrive_TransferScheduler_Mutex')
            $hasMutexLock = $schedulerMutex.WaitOne(0, $false)
        } catch [System.Threading.AbandonedMutexException] {
            $hasMutexLock = $true
        } catch {
            # Fail closed: if neither named mutex can be acquired, do not schedule
            # transfers without cross-process ownership.
            $hasMutexLock = $false
        }
    }

    if (-not $hasMutexLock) {
        if ($schedulerMutex) { try { $schedulerMutex.Dispose() } catch { } }
        return (Get-CloudTransferQueue)
    }

    try {
        $now = [DateTime]::UtcNow
        $stateChanged = $false
        $preflightInventoryCache = if ($PreflightInventoryCache) {
            $PreflightInventoryCache
        } else {
            [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
        }
        $remoteVerificationResults = if ($RemoteVerificationResults) {
            $RemoteVerificationResults
        } else {
            [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
        }
        $remoteCheckDeferredQueueIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

        if ([string]::IsNullOrEmpty($GlobalBandwidthLimit)) {
            try {
                if (Get-Command Get-EffectiveBandwidthLimitRate -ErrorAction SilentlyContinue) {
                    $GlobalBandwidthLimit = Get-EffectiveBandwidthLimitRate
                }
            } catch { }
        }

        # Step 1: Monitor active workers, leases, and progress
        foreach ($item in @($script:CloudTransferQueue)) {
            $status = [string]$item['Status']

            # Fail closed on an unresolved operation. The record and its files stay
            # intact; only scheduling is blocked until reconciliation is explicit.
            if ($status -notin @('Completed and remotely confirmed', 'Completed', 'Failed', 'Cancelled', 'Superseded')) {
                $op = if ($item.ContainsKey('OperationType')) { [string]$item['OperationType'] } else { '' }
                $dir = if ($item.ContainsKey('Direction')) { [string]$item['Direction'] } else { '' }
                $recStatus = if ($item.ContainsKey('ReconciliationStatus')) { [string]$item['ReconciliationStatus'] } else { '' }
                if ([string]::IsNullOrWhiteSpace($op) -or $op -eq 'Unknown' -or [string]::IsNullOrWhiteSpace($dir) -or $dir -eq 'Unknown' -or $recStatus -eq 'Required') {
                    $jobOperation = Get-CloudTransferJobOperation -Job $item
                    if (-not $jobOperation.IsValid) {
                        if ($status -ne 'Needs reconciliation: operation unresolved') {
                            if ([string]::IsNullOrWhiteSpace([string]$item['StatusBeforeReconciliation'])) {
                                $item['StatusBeforeReconciliation'] = $status
                            }
                            $item['Status'] = 'Needs reconciliation: operation unresolved'
                            $item['ReconciliationStatus'] = 'Required'
                            $item['LastError'] = [string]$jobOperation.Reason
                            $item['WorkerPid'] = 0
                            $item['WorkerLeaseUtc'] = $null
                            $item['JobId'] = ''
                            $stateChanged = $true
                        }
                        continue
                    }
                }
            }

            # Worker lease watchdog & abandoned job reclaim
            if ($status -eq 'Uploading') {
                $workerPid = if ($item.ContainsKey('WorkerPid')) { [int]$item['WorkerPid'] } else { 0 }
                $isProcessAlive = $false
                if ($workerPid -gt 0) {
                    try {
                        $p = [System.Diagnostics.Process]::GetProcessById($workerPid)
                        if (-not $p.HasExited) { $isProcessAlive = $true }
                    } catch {
                        $isProcessAlive = $false
                    }
                } elseif ($item.ContainsKey('JobId') -and $item['JobId'] -and $script:ActiveTransferJobs.ContainsKey([string]$item['JobId'])) {
                    $actJob = $script:ActiveTransferJobs[[string]$item['JobId']]
                    if ($actJob.Process -and -not $actJob.Process.HasExited) {
                        $isProcessAlive = $true
                    }
                }

                $leaseAge = 0.0
                if ($item.ContainsKey('WorkerLeaseUtc') -and ($item['WorkerLeaseUtc'] -is [DateTime])) {
                    $leaseAge = ($now - [DateTime]$item['WorkerLeaseUtc']).TotalSeconds
                }

                $lastProgressAge = 0.0
                if ($item.ContainsKey('LastProgressUtc') -and ($item['LastProgressUtc'] -is [DateTime])) {
                    $lastProgressAge = ($now - [DateTime]$item['LastProgressUtc']).TotalSeconds
                }
                if ($isProcessAlive -and $lastProgressAge -ge 300.0) {
                    $activeJobId = [string]$item['JobId']
                    try { Stop-CloudTransfer -JobId $activeJobId | Out-Null } catch { }
                    $item['WorkerPid'] = 0
                    $item['WorkerLeaseUtc'] = $null
                    $item['JobId'] = ''
                    $retries = [int]$item['RetryCount']
                    $maxR = [int]$item['MaxRetries']
                    if ($retries -lt $maxR) {
                        $item['RetryCount'] = $retries + 1
                        $item['NextRetryUtc'] = $now.AddSeconds((Get-TransferRetryDelaySeconds -RetryCount ([int]$item['RetryCount']) -ErrorMessage 'stalled transfer worker'))
                        $item['Status'] = 'Waiting for network/provider'
                        $item['LastError'] = 'Owned transfer worker made no byte progress for 300 seconds and was stopped for a bounded retry.'
                    } else {
                        $item['Status'] = 'Failed'
                        $item['LastError'] = 'Owned transfer worker remained stalled through the retry limit. Check connectivity and retry manually.'
                        $item['CompletedUtc'] = $now
                    }
                    $stateChanged = $true
                    continue
                }

                if (-not $isProcessAlive -and ($leaseAge -gt 60.0 -or ($workerPid -gt 0 -and -not $script:ActiveTransferJobs.ContainsKey([string]$item['JobId'])))) {
                    # Reclaim abandoned worker
                    $item['WorkerPid'] = 0
                    $item['WorkerLeaseUtc'] = $null
                    $retries = [int]$item['RetryCount']
                    $maxR = [int]$item['MaxRetries']
                    if ($retries -lt $maxR) {
                        $item['RetryCount'] = $retries + 1
                        $backoff = Get-TransferRetryDelaySeconds -RetryCount ([int]$item['RetryCount']) -ErrorMessage 'worker process disconnected'
                        $item['NextRetryUtc'] = $now.AddSeconds($backoff)
                        $item['Status'] = 'Waiting for network/provider'
                        $item['LastError'] = "Worker process disconnected. Reclaimed for retry."
                    } else {
                        $item['Status'] = 'Failed'
                        $item['LastError'] = "Worker process died and max retries exceeded."
                        $item['CompletedUtc'] = $now
                    }
                    $item['JobId'] = ''
                    $stateChanged = $true
                    continue
                }
            }

            if ($status -eq 'Uploading' -and -not [string]::IsNullOrEmpty([string]$item['JobId'])) {
                $jobId = [string]$item['JobId']
                $jobStatus = Get-CloudTransferStatus -JobId $jobId
                if ($null -ne $jobStatus) {
                    $previousBytes = [int64]$item['BytesTransferred']
                    $item['Percentage'] = [double]$jobStatus.Percentage
                    $item['SmoothedSpeed'] = [double]$jobStatus.SmoothedSpeed
                    $item['EtaSeconds'] = $jobStatus.EtaSeconds
                    $item['BytesTransferred'] = [int64]$jobStatus.BytesTransferred
                    $item['WorkerLeaseUtc'] = $now
                    if ([int64]$jobStatus.BytesTransferred -gt $previousBytes) {
                        $item['LastProgressUtc'] = $now
                    }
                    if ($jobStatus.TotalBytes -gt 0L) {
                        $item['FileSizeBytes'] = [int64]$jobStatus.TotalBytes
                    }

                    if ($jobStatus.Status -eq 'Remotely confirmed' -or $jobStatus.VerificationStatus -eq 'Remotely confirmed') {
                        $item['Status'] = 'Completed and remotely confirmed'
                        $item['Percentage'] = 100.0
                        $item['CompletedUtc'] = [DateTime]::UtcNow
                        $item['WorkerPid'] = 0
                        if ($jobStatus.Contains('RemoteHash')) {
                            $item['RemoteHash'] = [string]$jobStatus.RemoteHash
                        }
                        if ($jobStatus.Contains('VerificationType')) {
                            $item['VerificationType'] = [string]$jobStatus.VerificationType
                        }
                        $stateChanged = $true

                        # Record remote confirmation to durable deduplication ledger
                        if (Get-Command Record-CloudDedupVerifiedFile -ErrorAction SilentlyContinue) {
                            try {
                                $remTarget = if ($item.ContainsKey('DestinationFilePath') -and $item['DestinationFilePath']) { [string]$item['DestinationFilePath'] } else { [string]$item['FileName'] }
                                $remFmt = if ($item.ContainsKey('Format') -and $item['Format']) { [string]$item['Format'] } else { '' }
                                $remHash = if ($item.ContainsKey('RemoteHash') -and $item['RemoteHash']) { [string]$item['RemoteHash'] } else { '' }
                                Record-CloudDedupVerifiedFile `
                                    -AccountId ([string]$item['AccountId']) `
                                    -ProviderId ([string]$item['ProviderId']) `
                                    -RemotePath $remTarget `
                                    -SizeBytes ([int64]$item['FileSizeBytes']) `
                                    -Format $remFmt `
                                    -RemoteHash $remHash `
                                    -SkipPersist
                            } catch { }
                        }
                    } elseif ($jobStatus.Status -eq 'Verifying remote file' -or $jobStatus.VerificationStatus -eq 'Verifying remote file') {
                        $item['Status'] = 'Awaiting remote confirmation'
                        $item['NextRetryUtc'] = $now.AddSeconds(2)
                        $stateChanged = $true
                    } elseif ($jobStatus.Status -eq 'Awaiting remote confirmation' -or $jobStatus.VerificationStatus -eq 'Awaiting remote confirmation') {
                        $item['Status'] = 'Awaiting remote confirmation'
                        $item['LastError'] = if ($jobStatus.LastError) { [string]$jobStatus.LastError } else { 'Remote state is temporarily unknown.' }
                        $item['VerificationRetryCount'] = [int]$item['VerificationRetryCount'] + 1
                        if ([int]$item['VerificationRetryCount'] -ge 6) {
                            $item['Status'] = 'Needs attention: remote verification unavailable'
                        } else {
                            $item['NextRetryUtc'] = $now.AddSeconds((Get-TransferRetryDelaySeconds -RetryCount ([int]$item['VerificationRetryCount']) -ErrorMessage ([string]$item['LastError'])))
                        }
                        $stateChanged = $true
                    } elseif ($jobStatus.Status -eq 'Failed' -or $jobStatus.VerificationStatus -eq 'Failed') {
                        $err = if ($jobStatus.LastError) { [string]$jobStatus.LastError } else { 'Transfer process failed' }
                        $item['LastError'] = $err
                        $item['WorkerPid'] = 0

                        $isPerm = Test-IsPermanentTransferError -ErrorMessage $err
                        $retries = [int]$item['RetryCount']
                        $maxR = [int]$item['MaxRetries']

                        if (-not $isPerm -and $retries -lt $maxR) {
                            $item['RetryCount'] = $retries + 1
                            $backoff = Get-TransferRetryDelaySeconds -RetryCount ([int]$item['RetryCount']) -ErrorMessage $err
                            $item['NextRetryUtc'] = $now.AddSeconds($backoff)
                            $item['Status'] = 'Waiting for network/provider'
                            $item['JobId'] = ''
                        } else {
                            $item['Status'] = 'Failed'
                            $item['CompletedUtc'] = [DateTime]::UtcNow
                        }
                        $stateChanged = $true
                    } elseif ($jobStatus.Status -eq 'Cancelled') {
                        $item['Status'] = 'Cancelled'
                        $item['CompletedUtc'] = [DateTime]::UtcNow
                        $item['WorkerPid'] = 0
                        $stateChanged = $true
                    }
                }
            } elseif ($status -in @('Awaiting remote confirmation', 'Upload pending remote confirmation', 'Verifying remote file')) {
                $verificationDue = if ($item.ContainsKey('NextRetryUtc') -and $item['NextRetryUtc'] -is [DateTime]) { [DateTime]$item['NextRetryUtc'] } else { [DateTime]::MinValue }
                if ($verificationDue -gt $now) { continue }
                $verificationResult = $null
                if ($RequireCachedRemoteChecks) {
                    $verificationQueueId = [string]$item['QueueId']
                    if (-not $verificationQueueId -or -not $remoteVerificationResults.ContainsKey($verificationQueueId)) { continue }
                    $cachedVerification = $remoteVerificationResults[$verificationQueueId]
                    $expectedRevisionKey = Get-CloudTransferQueueItemRevisionKey -Job $item
                    if (-not [string]::Equals([string](Get-CloudTransferFieldValue $cachedVerification 'RevisionKey'), $expectedRevisionKey, [System.StringComparison]::Ordinal)) { continue }
                    $verificationResult = Get-CloudTransferFieldValue $cachedVerification 'Result' $null
                }
                # Strict progression: transition to the verification state.
                $item['Status'] = 'Verifying remote file'

                $vRes = $null
                if ($verificationResult) {
                    $vRes = $verificationResult
                } elseif (-not $RequireCachedRemoteChecks) {
                    try { $vRes = Test-CloudTransferJobDestination -Job $item } catch { }
                }

                if ($vRes -and $vRes['Verified']) {
                    $item['Status'] = 'Completed and remotely confirmed'
                    $item['Percentage'] = 100.0
                    $item['CompletedUtc'] = [DateTime]::UtcNow
                    $item['WorkerPid'] = 0
                    if ($vRes.Contains('RemoteHash')) {
                        $item['RemoteHash'] = [string]$vRes['RemoteHash']
                    }
                    if ($vRes.Contains('VerificationType')) {
                        $item['VerificationType'] = [string]$vRes['VerificationType']
                    }
                    $stateChanged = $true

                    # Record remote confirmation to durable deduplication ledger
                    if (Get-Command Record-CloudDedupVerifiedFile -ErrorAction SilentlyContinue) {
                        try {
                            $remTarget = if ($item.ContainsKey('DestinationFilePath') -and $item['DestinationFilePath']) { [string]$item['DestinationFilePath'] } else { [string]$item['FileName'] }
                            $remFmt = if ($item.ContainsKey('Format') -and $item['Format']) { [string]$item['Format'] } else { '' }
                            $remHash = if ($item.ContainsKey('RemoteHash') -and $item['RemoteHash']) { [string]$item['RemoteHash'] } else { '' }
                            Record-CloudDedupVerifiedFile `
                                -AccountId ([string]$item['AccountId']) `
                                -ProviderId ([string]$item['ProviderId']) `
                                -RemotePath $remTarget `
                                -SizeBytes ([int64]$item['FileSizeBytes']) `
                                -Format $remFmt `
                                -RemoteHash $remHash `
                                -SkipPersist
                        } catch { }
                    }
                } elseif ($vRes -and $vRes['Status'] -eq 'Failed' -and [string]$vRes['Reason'] -match '(?i)(not found|size mismatch)') {
                    $retries = [int]$item['RetryCount']
                    $maxR = [int]$item['MaxRetries']
                    if ($retries -lt $maxR) {
                        $item['RetryCount'] = $retries + 1
                        $backoff = Get-TransferRetryDelaySeconds -RetryCount ([int]$item['RetryCount']) -ErrorMessage ([string]$vRes['Reason'])
                        $item['NextRetryUtc'] = $now.AddSeconds($backoff)
                        $item['Status'] = 'Waiting for network/provider'
                        $item['JobId'] = ''
                    } else {
                        $item['Status'] = 'Failed'
                        $item['LastError'] = [string]$vRes['Reason']
                        $item['CompletedUtc'] = [DateTime]::UtcNow
                    }
                    $stateChanged = $true
                } else {
                    $item['VerificationRetryCount'] = [int]$item['VerificationRetryCount'] + 1
                    $item['LastError'] = if ($vRes -and $vRes['Reason']) { [string]$vRes['Reason'] } else { 'Remote state could not be verified.' }
                    if ([int]$item['VerificationRetryCount'] -ge 6) {
                        $item['Status'] = 'Needs attention: remote verification unavailable'
                    } else {
                        $item['Status'] = 'Awaiting remote confirmation'
                        $item['NextRetryUtc'] = $now.AddSeconds((Get-TransferRetryDelaySeconds -RetryCount ([int]$item['VerificationRetryCount']) -ErrorMessage ([string]$item['LastError'])))
                    }
                    $stateChanged = $true
                }
            }
        }

        # Step 2: Concurrency bounds by the cloud provider that owns the transfer.
        # A download is bounded by its source provider; an upload or cloud copy by
        # its destination provider.
        $activeStatuses = @('Uploading', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')
        $tbActiveCount = 0
        $gdActiveCount = 0
        $otherActiveCount = 0
        foreach ($activeItem in @($script:CloudTransferQueue)) {
            if ($null -eq $activeItem -or [string]$activeItem['Status'] -notin $activeStatuses) { continue }
            $activeOperation = Get-CloudTransferJobOperation -Job $activeItem
            $concProvider = if ($activeOperation.IsValid -and $activeOperation.OperationType -eq 'Download') {
                [string]$activeOperation.SourceProvider
            } elseif ($activeOperation.IsValid) {
                [string]$activeOperation.DestinationProvider
            } else {
                'unknown'
            }
            switch ($concProvider) {
                'terabox' { $tbActiveCount++ }
                'gdrive' { $gdActiveCount++ }
                'vps' { $otherActiveCount++ }
                'proton' { $otherActiveCount++ }
                'mega' { $otherActiveCount++ }
                's3' { $otherActiveCount++ }
                default { $otherActiveCount++ }
            }
        }

        $totalActiveCount = $tbActiveCount + $gdActiveCount + $otherActiveCount

        # Step 3: Schedule next eligible queued items
        while ($totalActiveCount -lt $MaxConcurrent) {
            $eligible = $null
            foreach ($q in @($script:CloudTransferQueue)) {
                if ($null -eq $q) { continue }
                if ($RequireCachedRemoteChecks -and $q.ContainsKey('QueueId') -and $remoteCheckDeferredQueueIds.Contains([string]$q['QueueId'])) { continue }
                if ([string]$q['ReconciliationStatus'] -eq 'Required') { continue }

                $canRun = $false
                if ($q['Status'] -eq 'Queued') {
                    $canRun = $true
                } elseif ($q['Status'] -eq 'Waiting for network/provider') {
                    $retryTime = if ($q.ContainsKey('NextRetryUtc') -and ($q['NextRetryUtc'] -is [DateTime])) { [DateTime]$q['NextRetryUtc'] } else { [DateTime]::MinValue }
                    if ($retryTime -le $now) {
                        $canRun = $true
                    }
                }

                if ($canRun) {
                    $qOperation = Get-CloudTransferJobOperation -Job $q
                    if (-not $qOperation.IsValid) { continue }
                    $concProvider = if ($qOperation.OperationType -eq 'Download') { [string]$qOperation.SourceProvider } else { [string]$qOperation.DestinationProvider }
                    if ($concProvider -eq 'terabox' -and $tbActiveCount -ge 2) {
                        continue # Bounded: TeraBox max 2 concurrent workers
                    }
                    if ($concProvider -eq 'gdrive' -and $gdActiveCount -ge 4) {
                        continue # Bounded: Google Drive max 4 concurrent workers
                    }

                    $eligible = $q
                    break
                }
            }

            if (-not $eligible) {
                break
            }

            $eligibleOperation = Get-CloudTransferJobOperation -Job $eligible
            if (-not $eligibleOperation.IsValid) { continue }

            # The source-revision guard only applies to a local source. A remote
            # source path is not a local file and must not be reported as missing.
            if ($eligibleOperation.OperationType -eq 'Upload' -and
                $eligible.ContainsKey('TransferKey') -and $eligible['TransferKey'] -and
                $eligible.ContainsKey('SourceLastWriteUtc') -and $eligible['SourceLastWriteUtc']) {
                $sourceChanged = $false
                $sourceError = ''
                if (-not (Test-Path -LiteralPath ([string]$eligible['SourcePath']) -PathType Leaf)) {
                    $sourceChanged = $true
                    $sourceError = 'Source file is missing; restore it and rescan the folder.'
                } else {
                    $currentSource = [System.IO.FileInfo]::new([string]$eligible['SourcePath'])
                    if ([int64]$currentSource.Length -ne [int64]$eligible['FileSizeBytes'] -or
                        $currentSource.LastWriteTimeUtc.ToString('o') -ne [string]$eligible['SourceLastWriteUtc']) {
                        $sourceChanged = $true
                        $sourceError = 'Source file changed after queueing; rescan the folder to queue the current version.'
                    }
                }
                if ($sourceChanged) {
                    $eligible['Status'] = 'Needs attention: source file changed'
                    $eligible['LastError'] = $sourceError
                    $eligible['WorkerPid'] = 0
                    $eligible['CompletedUtc'] = $null
                    $stateChanged = $true
                    continue
                }
            }

            # Rapid pre-transfer deduplication check:
            # If the file is already present in cloud storage with identical format and size,
            # skip sending it again to save bandwidth and time.
            if ($eligibleOperation.OperationType -eq 'Upload') {
                $destAcc = $eligible['DestinationAccount']
                $srcPath = [string]$eligible['SourcePath']
                $destFileRel = ''
                if ($eligible.ContainsKey('DestinationFilePath') -and $eligible['DestinationFilePath']) {
                    $destFileRel = [string]$eligible['DestinationFilePath']
                } else {
                    $destFileRel = [string]$eligible['FileName']
                }
                $destParentRel = if ($destFileRel.Contains('/')) { $destFileRel.Substring(0, $destFileRel.LastIndexOf('/')) } else { '' }
                $dstAccId = if ($eligible.ContainsKey('DestinationAccountId') -and $eligible['DestinationAccountId']) { [string]$eligible['DestinationAccountId'] } else { [string](Get-CloudTransferFieldValue $destAcc 'Id') }
                $dstProvId = if ($eligible.ContainsKey('DestinationProvider') -and $eligible['DestinationProvider']) { [string]$eligible['DestinationProvider'] } else { [string](Get-CloudTransferFieldValue $destAcc 'ProviderId') }
                $inventoryCacheKey = Get-CloudTransferInventoryCacheKey -AccountId $dstAccId -ProviderId $dstProvId -FolderPath $destParentRel
                if ($RequireCachedRemoteChecks -and (
                    -not $preflightInventoryCache.ContainsKey($inventoryCacheKey) -or
                    -not (Get-Command Get-RemoteFileInventoryMap -ErrorAction SilentlyContinue) -or
                    -not (Get-Command Classify-TransferCandidate -ErrorAction SilentlyContinue))) {
                    [void]$remoteCheckDeferredQueueIds.Add([string]$eligible['QueueId'])
                    continue
                }

                try {
                    $fileSize = if ($eligible.ContainsKey('FileSizeBytes')) { [int64]$eligible['FileSizeBytes'] } else { 0L }

                    if ((Get-Command Get-RemoteFileInventoryMap -ErrorAction SilentlyContinue) -and (Get-Command Classify-TransferCandidate -ErrorAction SilentlyContinue)) {
                        if (-not $preflightInventoryCache.ContainsKey($inventoryCacheKey)) {
                            try {
                                $preflightMap = Get-RemoteFileInventoryMap `
                                    -DestinationAccount $destAcc `
                                    -DestinationFolderPaths @($destParentRel) `
                                    -BypassLedger
                            } catch {
                                $preflightMap = [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::Ordinal)
                                $scopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", $destParentRel
                                $preflightMap[$scopeKey] = [ordered]@{ Name = ''; RelPath = $destParentRel; SizeBytes = 0L; Format = ''; Extension = ''; Source = 'LiveProviderInventoryUnavailableScope' }
                            }
                            $preflightInventoryCache[$inventoryCacheKey] = $preflightMap
                        }
                        $preflightCandidate = Classify-TransferCandidate `
                            -LocalFilePath $srcPath `
                            -DestinationRelativePath $destFileRel `
                            -RemoteInventoryMap $preflightInventoryCache[$inventoryCacheKey] `
                            -DestinationAccount $destAcc
                        $dedupCheck = [ordered]@{
                            IsPresent = ($preflightCandidate.Status -eq 'AlreadyInCloud')
                            Status = [string]$preflightCandidate.Status
                            RemoteSizeBytes = [int64]$preflightCandidate.RemoteSizeBytes
                            Format = [string]$preflightCandidate.RemoteFormat
                            Reason = [string]$preflightCandidate.Reason
                        }
                    } elseif (Get-Command Test-RemoteCloudFileDeduplication -ErrorAction SilentlyContinue) {
                        $dedupCheck = Test-RemoteCloudFileDeduplication `
                            -AccountId $dstAccId `
                            -ProviderId $dstProvId `
                            -RemotePath $destFileRel `
                            -LocalSizeBytes $fileSize `
                            -LocalFilePath $srcPath `
                            -Account $destAcc `
                            -RequireLiveCheck
                    }

                    if ($dedupCheck -and $dedupCheck.IsPresent) {
                        $eligible['Status'] = 'Completed and remotely confirmed'
                        $eligible['Percentage'] = 100.0
                        $eligible['BytesTransferred'] = $fileSize
                        $eligible['CompletedUtc'] = [DateTime]::UtcNow
                        $eligible['WorkerPid'] = 0
                        $eligible['VerificationType'] = 'PreTransferDeduplication'
                        $eligible['LastError'] = [string]$dedupCheck.Reason
                        $stateChanged = $true
                        continue
                    } elseif ($dedupCheck -and $dedupCheck.Status -eq 'Unavailable') {
                        # An unavailable provider cannot prove a destination file is
                        # absent. Keep this durable job queued for a later live check.
                        $eligible['Status'] = 'Waiting for network/provider'
                        $eligible['LastError'] = [string]$dedupCheck.Reason
                        $eligible['NextRetryUtc'] = [DateTime]::UtcNow.AddSeconds(15)
                        $eligible['WorkerPid'] = 0
                        $eligible['JobId'] = ''
                        $stateChanged = $true
                        continue
                    }
                } catch { }
            } elseif ($eligibleOperation.OperationType -eq 'CloudCopy' -and [string]$eligible['ConflictAction'] -eq 'Skip') {
                $srcAcc = $eligible['SourceAccount']
                $destAcc = $eligible['DestinationAccount']
                $srcPath = Normalize-CloudPath -Path ([string]$eligible['SourcePath'])
                $destFileRel = Get-CloudTransferJobDestinationPath -Job $eligible
                $fileSize = [int64]$eligible['FileSizeBytes']
                $srcParentRel = if ($srcPath.Contains('/')) { $srcPath.Substring(0, $srcPath.LastIndexOf('/')) } else { '' }
                $destParentRel = if ($destFileRel.Contains('/')) { $destFileRel.Substring(0, $destFileRel.LastIndexOf('/')) } else { '' }
                $srcAccId = [string](Get-CloudTransferFieldValue $eligible 'SourceAccountId')
                $srcProvId = [string](Get-CloudTransferFieldValue $eligible 'SourceProvider')
                $dstAccId = [string](Get-CloudTransferFieldValue $eligible 'DestinationAccountId')
                $dstProvId = [string](Get-CloudTransferFieldValue $eligible 'DestinationProvider')
                $sourceInventoryKey = Get-CloudTransferInventoryCacheKey -AccountId $srcAccId -ProviderId $srcProvId -FolderPath $srcParentRel
                $destinationInventoryKey = Get-CloudTransferInventoryCacheKey -AccountId $dstAccId -ProviderId $dstProvId -FolderPath $destParentRel
                if ($RequireCachedRemoteChecks -and (
                    -not $preflightInventoryCache.ContainsKey($sourceInventoryKey) -or
                    -not $preflightInventoryCache.ContainsKey($destinationInventoryKey))) {
                    [void]$remoteCheckDeferredQueueIds.Add([string]$eligible['QueueId'])
                    continue
                }
                $dedupCheck = $null

                if (Get-Command Get-RemoteFileInventoryMap -ErrorAction SilentlyContinue) {
                    foreach ($inventoryRequest in @(
                        @{ Key = $sourceInventoryKey; Account = $srcAcc; Folder = $srcParentRel },
                        @{ Key = $destinationInventoryKey; Account = $destAcc; Folder = $destParentRel }
                    )) {
                        if ($preflightInventoryCache.ContainsKey([string]$inventoryRequest['Key'])) { continue }
                        try {
                            $inventoryMap = Get-RemoteFileInventoryMap `
                                -DestinationAccount $inventoryRequest['Account'] `
                                -DestinationFolderPaths @([string]$inventoryRequest['Folder']) `
                                -BypassLedger
                        } catch {
                            $inventoryMap = [System.Collections.Generic.Dictionary[string, hashtable]]::new([System.StringComparer]::Ordinal)
                            $scopeKey = '{0}:{1}' -f "`0nscd_live_inventory_scope", [string]$inventoryRequest['Folder']
                            $inventoryMap[$scopeKey] = [ordered]@{ Name = ''; RelPath = [string]$inventoryRequest['Folder']; SizeBytes = 0L; Format = ''; Extension = ''; Source = 'LiveProviderInventoryUnavailableScope' }
                        }
                        $preflightInventoryCache[[string]$inventoryRequest['Key']] = $inventoryMap
                    }

                    $candidateStatus = Get-RemoteCloudCopyCandidateStatus `
                        -SourceInventoryMap $preflightInventoryCache[$sourceInventoryKey] `
                        -DestinationInventoryMap $preflightInventoryCache[$destinationInventoryKey] `
                        -SourcePath $srcPath `
                        -DestinationFilePath $destFileRel `
                        -ExpectedSizeBytes $fileSize `
                        -ExpectedSourceLastWriteUtc ([string](Get-CloudTransferFieldValue $eligible 'SourceLastWriteUtc'))
                    $dedupCheck = [ordered]@{
                        Status = [string]$candidateStatus.Status
                        IsPresent = ([string]$candidateStatus.Status -eq 'AlreadyInCloud')
                        Reason = [string]$candidateStatus.Reason
                    }
                } else {
                    $dedupCheck = [ordered]@{
                        Status = 'Unavailable'
                        IsPresent = $false
                        Reason = 'Live provider inventory is unavailable; cloud copy is paused to prevent a duplicate transfer.'
                    }
                }

                if ($dedupCheck.Status -eq 'AlreadyInCloud') {
                    $eligible['Status'] = 'Completed and remotely confirmed'
                    $eligible['Percentage'] = 100.0
                    $eligible['BytesTransferred'] = $fileSize
                    $eligible['CompletedUtc'] = [DateTime]::UtcNow
                    $eligible['WorkerPid'] = 0
                    $eligible['JobId'] = ''
                    $eligible['VerificationType'] = 'PreTransferDeduplication'
                    $eligible['DeduplicationStatus'] = 'AlreadyInCloud'
                    $eligible['LastError'] = [string]$dedupCheck.Reason
                    $stateChanged = $true
                    continue
                } elseif ($dedupCheck.Status -eq 'Unavailable') {
                    $eligible['Status'] = 'Waiting for network/provider'
                    $eligible['LastError'] = [string]$dedupCheck.Reason
                    $eligible['NextRetryUtc'] = [DateTime]::UtcNow.AddSeconds(15)
                    $eligible['WorkerPid'] = 0
                    $eligible['JobId'] = ''
                    $stateChanged = $true
                    continue
                } elseif ($dedupCheck.Status -in @('SourceMissing', 'SourceChanged')) {
                    $eligible['Status'] = 'Needs attention: cloud source changed'
                    $eligible['LastError'] = [string]$dedupCheck.Reason
                    $eligible['WorkerPid'] = 0
                    $eligible['JobId'] = ''
                    $stateChanged = $true
                    continue
                }
            }

            # Launch transfer for eligible item
            $eligible['Status'] = 'Uploading'
            $eligible['StartedUtc'] = [DateTime]::UtcNow
            $eligible['WorkerLeaseUtc'] = [DateTime]::UtcNow
            $eligible['LastProgressUtc'] = [DateTime]::UtcNow
            $eligibleBw = if ($eligible.ContainsKey('BandwidthLimit') -and $eligible['BandwidthLimit']) { [string]$eligible['BandwidthLimit'] } else { $GlobalBandwidthLimit }

            $destDirToPass = if ($eligibleOperation.OperationType -eq 'Download') {
                if ($eligible.ContainsKey('DestinationDirectory') -and $eligible['DestinationDirectory']) {
                    [string]$eligible['DestinationDirectory']
                } else {
                    [string]$eligible['DestinationPath']
                }
            } elseif ($eligible.ContainsKey('DestinationDirectory') -and $eligible['DestinationDirectory']) {
                [string]$eligible['DestinationDirectory']
            } elseif ($eligible.ContainsKey('DestinationPath')) {
                [string]$eligible['DestinationPath']
            } else {
                ''
            }

            try {
                $job = Start-CloudTransfer `
                    -SourceAccount $eligible['SourceAccount'] `
                    -SourcePath $eligible['SourcePath'] `
                    -DestinationAccount $eligible['DestinationAccount'] `
                    -DestinationPath $destDirToPass `
                    -ConflictAction $eligible['ConflictAction'] `
                    -IsMove:$eligible['IsMove'] `
                    -OperationType $eligibleOperation.OperationType `
                    -FileSizeBytes $(if ($eligibleOperation.OperationType -eq 'CloudCopy') { [int64]$eligible['FileSizeBytes'] } else { 0L }) `
                    -BandwidthLimit $eligibleBw

                $eligible['JobId'] = $job.JobId
                $eligible['WorkerPid'] = if ($job.Process) { $job.Process.Id } else { 0 }
                $totalActiveCount++
                $concProvider = if ($eligibleOperation.OperationType -eq 'Download') { [string]$eligibleOperation.SourceProvider } else { [string]$eligibleOperation.DestinationProvider }
                if ($concProvider -eq 'terabox') { $tbActiveCount++ } else { $gdActiveCount++ }
                $stateChanged = $true
            } catch {
                $err = $_.Exception.Message
                $eligible['LastError'] = $err
                $eligible['WorkerPid'] = 0
                $isPerm = Test-IsPermanentTransferError -ErrorMessage $err
                $retries = [int]$eligible['RetryCount']
                $maxR = [int]$eligible['MaxRetries']

                if (-not $isPerm -and $retries -lt $maxR) {
                    $eligible['RetryCount'] = $retries + 1
                    $backoff = Get-TransferRetryDelaySeconds -RetryCount ([int]$eligible['RetryCount']) -ErrorMessage $err
                    $eligible['NextRetryUtc'] = [DateTime]::UtcNow.AddSeconds($backoff)
                    $eligible['Status'] = 'Waiting for network/provider'
                    $eligible['JobId'] = ''
                } else {
                    $eligible['Status'] = 'Failed'
                    $eligible['CompletedUtc'] = [DateTime]::UtcNow
                }
                $stateChanged = $true
            }
        }

        # Completed cache-recovery jobs remain durable until the exact staged source
        # and paired metadata have been safely removed. A lock, changed revision, or
        # unavailable cache root leaves a retryable cleanup status on the job.
        if (-not $DeferStagedCleanup) {
            foreach ($cleanupJob in @($script:CloudTransferQueue)) {
                if ([string]$cleanupJob['Status'] -ne 'Completed and remotely confirmed' -or -not [bool]$cleanupJob['RecoveredFromVfsCache']) { continue }
                $previousCleanupStatus = [string]$cleanupJob['StagedCleanupStatus']
                $cleanupResult = Invoke-ConfirmedStagedVfsSourceCleanup -Job $cleanupJob
                if ([string]$cleanupJob['StagedCleanupStatus'] -ne $previousCleanupStatus) { $stateChanged = $true }
            }
        }

        if ($stateChanged) {
            Save-DurableTransferQueue | Out-Null
            if (Get-Command Save-CloudDedupLedger -ErrorAction SilentlyContinue) {
                try { Save-CloudDedupLedger } catch { }
            }
        }

        return (Get-CloudTransferQueue)
    } finally {
        if ($hasMutexLock -and $schedulerMutex) {
            try { $schedulerMutex.ReleaseMutex() } catch { }
            try { $schedulerMutex.Dispose() } catch { }
        }
    }
}

function Stop-CloudTransferQueueItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$QueueId
    )

    $item = $null
    foreach ($q in @($script:CloudTransferQueue)) {
        if ($q.ContainsKey('QueueId') -and $q['QueueId'] -eq $QueueId) {
            $item = $q
            break
        } elseif ($q.ContainsKey('JobId') -and $q['JobId'] -eq $QueueId) {
            $item = $q
            break
        }
    }
    if (-not $item) { return $false }

    if ($item.ContainsKey('JobId') -and $item['JobId']) {
        try {
            Stop-CloudTransfer -JobId [string]$item['JobId'] | Out-Null
        } catch { }
    }
    $item['Status'] = 'Cancelled'
    $item['CompletedUtc'] = [DateTime]::UtcNow
    $item['WorkerPid'] = 0
    Save-DurableTransferQueue | Out-Null
    return $true
}

function Clear-CloudTransferQueue {
    [CmdletBinding()]
    param(
        [switch]$All = $false,
        [switch]$DeferStagedCleanup
    )

    $preserveForCleanup = [System.Collections.Generic.List[object]]::new()
    if ($All) {
        foreach ($item in @($script:CloudTransferQueue)) {
            if ($item.ContainsKey('JobId') -and $item['JobId'] -and $item['Status'] -in @('Uploading', 'Upload pending remote confirmation', 'Awaiting remote confirmation', 'Verifying remote file')) {
                try { Stop-CloudTransfer -JobId [string]$item['JobId'] | Out-Null } catch { }
            }
            if ($item['Status'] -eq 'Completed and remotely confirmed' -and [bool]$item['RecoveredFromVfsCache']) {
                if ($DeferStagedCleanup) {
                    $item['ClearWhenStagedCleanupCompletes'] = $true
                    $preserveForCleanup.Add($item)
                } else {
                    $cleanupResult = Invoke-ConfirmedStagedVfsSourceCleanup -Job $item
                    if (-not $cleanupResult.Success) { $preserveForCleanup.Add($item) }
                }
            }
        }
        $script:CloudTransferQueue.Clear()
        foreach ($pendingCleanupJob in $preserveForCleanup) { [void]$script:CloudTransferQueue.Add($pendingCleanupJob) }
    } else {
        # Harvest settlement evidence before the completed jobs disappear.
        Update-CloudTransferSettledStagedLedger -Jobs @($script:CloudTransferQueue)
        $toRemove = @($script:CloudTransferQueue | Where-Object { $_['Status'] -in @('Completed and remotely confirmed', 'Failed', 'Cancelled') })
        foreach ($rem in $toRemove) {
            if ($rem['Status'] -eq 'Completed and remotely confirmed' -and [bool]$rem['RecoveredFromVfsCache']) {
                if ($DeferStagedCleanup) {
                    $rem['ClearWhenStagedCleanupCompletes'] = $true
                    continue
                } else {
                    $cleanupResult = Invoke-ConfirmedStagedVfsSourceCleanup -Job $rem
                    if (-not $cleanupResult.Success) { continue }
                }
            }
            [void]$script:CloudTransferQueue.Remove($rem)
        }
    }

    Save-DurableTransferQueue | Out-Null
}


