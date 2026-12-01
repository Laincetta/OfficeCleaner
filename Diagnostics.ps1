function Get-PerformanceSample {
    $properties = @('IDProcess', 'Name', 'ElapsedTime', 'PercentProcessorTime', 'IODataBytesPersec', 'WorkingSet', 'Timestamp_Sys100NS')
    $raw = @(Get-CimInstance Win32_PerfRawData_PerfProc_Process -Property $properties -OperationTimeoutSec 5)
    $processes = @{}
    foreach ($process in $raw) {
        if ($process.IDProcess -eq 0 -or $process.IDProcess -eq $PID) { continue }
        $processes["$($process.IDProcess):$($process.ElapsedTime)"] = $process
    }
    $disk = $null
    try {
        $disk = Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -Property DiskReadBytesPersec, DiskWriteBytesPersec, Timestamp_PerfTime, Frequency_PerfTime -OperationTimeoutSec 5
    } catch { $disk = $null }
    [pscustomobject]@{ Time = [long]$raw[0].Timestamp_Sys100NS; Processes = $processes; Disk = $disk }
}

function Get-PerformanceSummary($Samples, [int]$ProcessorCount) {
    $totals = @{}
    $elapsed = 0.0; $intervals = 0
    $diskSeconds = 0.0; $diskBytes = 0.0
    $previous = $null
    foreach ($sample in $Samples) {
        $seconds = if ($previous) { ($sample.Time - $previous.Time) / 10000000.0 } else { 0 }
        if ($seconds -gt 0) { $elapsed += $seconds; $intervals++ }
        foreach ($entry in $sample.Processes.GetEnumerator()) {
            $current = $entry.Value
            if (-not $totals.ContainsKey($entry.Key)) {
                $totals[$entry.Key] = @{
                    Name = $current.Name; Id = $current.IDProcess; Memory = 0.0; PeakMemory = [long]0; MemorySamples = 0
                    CpuTime = 0.0; IOBytes = 0.0; PeakCpu = 0.0; PeakIO = 0.0
                    CpuActive = 0.0; IOActive = 0.0; Intervals = 0
                }
            }
            $stats = $totals[$entry.Key]
            $stats.Memory += $current.WorkingSet
            $stats.PeakMemory = [Math]::Max($stats.PeakMemory, [long]$current.WorkingSet)
            $stats.MemorySamples++
            if ($seconds -le 0 -or -not $previous.Processes.ContainsKey($entry.Key)) { continue }
            $before = $previous.Processes[$entry.Key]
            $cpu = ([long]$current.PercentProcessorTime - [long]$before.PercentProcessorTime) / (100000.0 * $ProcessorCount)
            $io = [long]$current.IODataBytesPersec - [long]$before.IODataBytesPersec
            if ($cpu -lt 0 -or $io -lt 0) { continue }
            $cpuRate = [Math]::Min($cpu / $seconds, 100)
            $ioRate = $io / $seconds
            $stats.CpuTime += $cpuRate * $seconds
            $stats.IOBytes += $io
            $stats.PeakCpu = [Math]::Max($stats.PeakCpu, $cpuRate)
            $stats.PeakIO = [Math]::Max($stats.PeakIO, $ioRate)
            if ($cpuRate -ge 1) { $stats.CpuActive += $seconds }
            if ($ioRate -ge 1MB) { $stats.IOActive += $seconds }
            $stats.Intervals++
        }
        if ($previous -and $previous.Disk -and $sample.Disk -and $sample.Disk.Frequency_PerfTime -gt 0) {
            $duration = ([long]$sample.Disk.Timestamp_PerfTime - [long]$previous.Disk.Timestamp_PerfTime) / [double]$sample.Disk.Frequency_PerfTime
            $read = [long]$sample.Disk.DiskReadBytesPersec - [long]$previous.Disk.DiskReadBytesPersec
            $written = [long]$sample.Disk.DiskWriteBytesPersec - [long]$previous.Disk.DiskWriteBytesPersec
            if ($duration -gt 0 -and $read -ge 0 -and $written -ge 0) { $diskSeconds += $duration; $diskBytes += $read + $written }
        }
        $previous = $sample
    }
    if ($intervals -eq 0) { throw 'Windows не вернула две последовательные точки замера.' }
    $processes = @(foreach ($stats in $totals.Values) {
        $labels = @(if ($stats.CpuActive -ge $elapsed / 2 -and $intervals -ge 2) { 'ЦП: устойчиво' } elseif ($stats.CpuActive -gt 0) { 'ЦП: всплески' }
            if ($stats.IOActive -ge $elapsed / 2 -and $intervals -ge 2) { 'Ввод-вывод: устойчиво' } elseif ($stats.IOActive -gt 0) { 'Ввод-вывод: всплески' })
        [pscustomobject]@{
            Name = $stats.Name; Id = $stats.Id; AvgCpu = $stats.CpuTime / $elapsed; PeakCpu = $stats.PeakCpu
            AvgIO = $stats.IOBytes / $elapsed; PeakIO = $stats.PeakIO; AvgMemory = [long]($stats.Memory / $stats.MemorySamples)
            PeakMemory = $stats.PeakMemory; Seen = $stats.MemorySamples; Intervals = $stats.Intervals; Pattern = $labels -join ' · '
        }
    })
    $diskRate = if ($diskSeconds -gt 0) { $diskBytes / $diskSeconds } else { $null }
    [pscustomobject]@{ Processes = $processes; Elapsed = $elapsed; Intervals = $intervals; Points = $Samples.Count; DiskRate = $diskRate }
}

function Measure-OfficePerformance([int]$Seconds, $Cancellation) {
    $samples = [Collections.Generic.List[object]]::new()
    $samples.Add((Get-PerformanceSample))
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $next = 0
    while ($next -lt $Seconds) {
        $next = [Math]::Min($Seconds, $next + 5)
        $wait = [int][Math]::Max(0, $next * 1000 - $clock.ElapsedMilliseconds)
        if ($Cancellation.WaitHandle.WaitOne($wait)) { return }
        $samples.Add((Get-PerformanceSample))
        if ($Cancellation.IsCancellationRequested) { return }
    }
    Get-PerformanceSummary $samples ([Environment]::ProcessorCount)
}
