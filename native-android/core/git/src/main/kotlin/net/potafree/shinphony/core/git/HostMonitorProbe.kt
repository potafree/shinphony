package net.potafree.shinphony.core.git

import java.util.Base64

/**
 * POSIX (Linux `/proc` + macOS `sysctl`/`vm_stat`/`netstat`/`df`/`ps`) and
 * sub-second `<0.5s` Windows PowerShell Host Monitor probes (iOS PR #1055 R2).
 *
 * One SSH exec per on-demand refresh: no PTY, no shell history, and the Windows
 * UTF-16LE base64 `-EncodedCommand` stays well below cmd.exe's 8191-char limit (< 8,000 chars).
 */
object HostMonitorProbe {
    const val MARKER: String = "__SHINMON_V1__"

    /**
     * Single POSIX batch covering Linux and macOS. Contains no double backslash
     * (`\\`) so fish/csh login shells do not collapse it inside single quotes.
     */
    val posixScript: String = """
        printf '__SHINMON_V1__\n'
        UNAME="${'$'}(uname -s 2>/dev/null || echo Unknown)"
        printf '__SHINMON_OS__\n%s\n' "${'$'}UNAME"
        printf '__SHINMON_TS__\n'; date +%s 2>/dev/null || true
        printf '__SHINMON_HOST__\n'; hostname 2>/dev/null || uname -n
        if [ "${'$'}UNAME" = "Darwin" ]; then
          printf '__SHINMON_PLATFORM__\n'; printf '%s %s (%s)\n' "${'$'}(sw_vers -productName 2>/dev/null)" "${'$'}(sw_vers -productVersion 2>/dev/null)" "${'$'}(uname -m)"
          printf '__SHINMON_CORES__\n'; sysctl -n hw.logicalcpu 2>/dev/null || echo 1
          printf '__SHINMON_UPTIME__\n'; sysctl -n kern.boottime 2>/dev/null
          printf '__SHINMON_LOAD__\n'; sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print ${'$'}1" "${'$'}2" "${'$'}3}'
          printf '__SHINMON_CPU_DARWIN__\n'; ps -Ao pcpu= 2>/dev/null | awk '{s+=${'$'}1} END {print s+0}'
          printf '__SHINMON_MEM_DARWIN__\n'; sysctl -n hw.memsize 2>/dev/null; vm_stat 2>/dev/null | grep -E 'page size|Pages (active|wired down|occupied by compressor)'; sysctl -n vm.swapusage 2>/dev/null
          printf '__SHINMON_NET_DARWIN__\n'; netstat -ibn 2>/dev/null | awk '/<Link#/ && ${'$'}1 !~ /^(lo|gif|stf|anpi|llw|awdl|bridge|utun|ap[0-9]|nan[0-9])/ {print ${'$'}1, ${'$'}7, ${'$'}10}'
          printf '__SHINMON_DISK__\n'; df -Pk 2>/dev/null | awk 'NR>1 && ${'$'}1 ~ /^\/dev\// {m=${'$'}6; for (i=7; i<=NF; i++) m=m" "${'$'}i; if (m !~ /^\/(System\/Volumes|private)\// && m != ("/Vol" "umes/Recovery")) print m"\t"${'$'}2"\t"${'$'}3"\t"${'$'}4}'
          printf '__SHINMON_PROC__\n'; LC_ALL=C ps -Arco pid=,user=,pcpu=,rss=,comm= 2>/dev/null | head -n 8
          printf '__SHINMON_PROCMEM__\n'; LC_ALL=C ps -Amco pid=,user=,pcpu=,rss=,comm= 2>/dev/null | head -n 8
        else
          printf '__SHINMON_PLATFORM__\n'; uname -smr 2>/dev/null
          printf '__SHINMON_CORES__\n'; nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1
          printf '__SHINMON_UPTIME__\n'; cat /proc/uptime 2>/dev/null
          printf '__SHINMON_LOAD__\n'; awk '{print ${'$'}1" "${'$'}2" "${'$'}3}' /proc/loadavg 2>/dev/null
          printf '__SHINMON_CPU_LINUX__\n'; head -n 1 /proc/stat 2>/dev/null
          printf '__SHINMON_MEM_LINUX__\n'; grep -E '^(MemTotal|MemAvailable|MemFree|Buffers|Cached|SwapTotal|SwapFree):' /proc/meminfo 2>/dev/null
          printf '__SHINMON_NET_LINUX__\n'; awk 'NR>2 {sub(/^ +/, ""); split(${'$'}0, a, /[: ]+/); if (a[1] !~ /^(lo|docker|veth|br-|virbr|tun|tap)/) print a[1], a[2], a[10]}' /proc/net/dev 2>/dev/null
          printf '__SHINMON_DISK__\n'; { df -Pk -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null || df -Pk 2>/dev/null; } | awk 'NR>1 && ${'$'}2 > 0 {m=${'$'}6; for (i=7; i<=NF; i++) m=m" "${'$'}i; print m"\t"${'$'}2"\t"${'$'}3"\t"${'$'}4}'
          printf '__SHINMON_PROC__\n'; LC_ALL=C ps -eo pid=,user=,pcpu=,rss=,comm= --sort=-pcpu 2>/dev/null | head -n 8
          printf '__SHINMON_PROCMEM__\n'; LC_ALL=C ps -eo pid=,user=,pcpu=,rss=,comm= --sort=-rss 2>/dev/null | head -n 8
        fi
    """.trimIndent()

    val posixCommand: String
        get() = "/bin/sh -c '" + posixScript.replace("'", "'\\''") + "'"

    /**
     * Exact port of iOS PR #1055 R2 sub-second projected `[wmisearcher]` + `.NET` BCL
     * Windows probe with invariant-culture numbers, zero slow module cmdlets,
     * per-drive try/catch, `Process.Dispose()`, `-1.0` CPU sort sentinel,
     * cross-metric tie-breakers, WMI null fallback, and `PROCESSOR_ARCHITEW6432`.
     */
    val windowsScript: String = listOf(
        "\$ErrorActionPreference='SilentlyContinue'",
        "\$ProgressPreference='SilentlyContinue'",
        "[Console]::OutputEncoding=[Text.UTF8Encoding]::new(\$false)",
        "\$env:PSModulePath=\"\$PSHOME\\Modules\"",
        "\$c=[Globalization.CultureInfo]::InvariantCulture",
        "function Wmi(\$s){\$q=[wmisearcher]\$s;try{foreach(\$x in \$q.Get()){return \$x}}catch{}finally{\$q.Dispose()}}",
        "\$o=Wmi 'SELECT Caption,Version,LastBootUpTime,TotalVisibleMemorySize,FreePhysicalMemory,SizeStoredInPagingFiles,FreeSpaceInPagingFiles FROM Win32_OperatingSystem'",
        "\$cpu=(Wmi \"SELECT PercentProcessorTime FROM Win32_PerfFormattedData_PerfOS_Processor WHERE Name='_Total'\").PercentProcessorTime",
        "\$arch=if(\$env:PROCESSOR_ARCHITEW6432){\$env:PROCESSOR_ARCHITEW6432}else{\$env:PROCESSOR_ARCHITECTURE}",
        "\$mono=[Diagnostics.Stopwatch]::GetTimestamp()/[Diagnostics.Stopwatch]::Frequency",
        "'__SHINMON_V1__'",
        "'__SHINMON_OS__';'Windows'",
        "'__SHINMON_TS__';[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()",
        "'__SHINMON_HOST__';[Environment]::MachineName",
        "'__SHINMON_PLATFORM__';if(\$o){\"$(\$o.Caption) \$(\$o.Version) (\$arch)\"}else{\"Windows \$([Environment]::OSVersion.Version) (\$arch)\"}",
        "'__SHINMON_CORES__';[Environment]::ProcessorCount",
        "'__SHINMON_UPTIME__';if(\$o.LastBootUpTime){[math]::Floor(([DateTime]::Now-[Management.ManagementDateTimeConverter]::ToDateTime(\$o.LastBootUpTime)).TotalSeconds)}else{[math]::Floor(\$mono)}",
        "'__SHINMON_MONO__';\$mono.ToString('F3',\$c)",
        "'__SHINMON_CPU_WINDOWS__';\$cpu",
        "'__SHINMON_MEM_WINDOWS__'",
        "if(\$o){foreach(\$k in @('TotalVisibleMemorySize','FreePhysicalMemory','SizeStoredInPagingFiles','FreeSpaceInPagingFiles')){\"\$k \$(\$o[\$k])\"}}",
        "'__SHINMON_NET_WINDOWS__'",
        "foreach(\$n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){if(\$n.NetworkInterfaceType -notin @('Loopback','Tunnel')){try{\$z=\$n.GetIPStatistics();\"$(\$n.Name)`t$(\$z.BytesReceived)`t$(\$z.BytesSent)\"}catch{}}}",
        "'__SHINMON_DISK__'",
        "foreach(\$d in [IO.DriveInfo]::GetDrives()){if(\$d.DriveType -eq 'Fixed' -and \$d.IsReady){try{\$t=\$d.TotalSize;\$f=\$d.AvailableFreeSpace;\"$(\$d.Name)`t$([math]::Floor(\$t/1KB))`t$([math]::Floor((\$t-\$f)/1KB))`t$([math]::Floor(\$f/1KB))\"}catch{}}}",
        "\$l=[Collections.Generic.List[object]]::new()",
        "foreach(\$p in [Diagnostics.Process]::GetProcesses()){try{\$i=\$p.Id;if(\$i -gt 0){\$t=\$null;if(\$i -gt 4){try{\$t=\$p.TotalProcessorTime.TotalSeconds}catch{}};\$cs=if(\$null -ne \$t){[double]\$t}else{-1.0};\$m=[long][math]::Floor(\$p.WorkingSet64/1KB);\$l.Add(@(\$i,\$t,\$cs,\$m,\$p.ProcessName))}}catch{}finally{\$p.Dispose()}}",
        "function F(\$r){\"$(\$r[0])`t`t$(if(\$null -ne \$r[1]){\$r[1].ToString('F2',\$c)})`t$(\$r[3])`t$(\$r[4])\"}",
        "function Top(\$s){\$l.Sort(\$s);for(\$i=0;\$i -lt [math]::Min(8,\$l.Count);\$i++){F \$l[\$i]}}",
        "'__SHINMON_PROC_WINDOWS__'",
        "Top ([Comparison[object]]{param(\$a,\$b) \$r=([double]\$b[2]).CompareTo([double]\$a[2]);if(\$r -ne 0){return \$r};([long]\$b[3]).CompareTo([long]\$a[3])})",
        "'__SHINMON_PROCMEM_WINDOWS__'",
        "Top ([Comparison[object]]{param(\$a,\$b) \$r=([long]\$b[3]).CompareTo([long]\$a[3]);if(\$r -ne 0){return \$r};([double]\$b[2]).CompareTo([double]\$a[2])})",
    ).joinToString("\n")

    val windowsCommand: String by lazy {
        val encoded = Base64.getEncoder().encodeToString(windowsScript.toByteArray(Charsets.UTF_16LE))
        "powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand $encoded"
    }
}
