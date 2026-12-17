@echo off
rem SteamAssetCollector-MUSE
rem Copyright (C) 2026 luoyanlian
rem SPDX-License-Identifier: GPL-3.0-only
rem This program may be redistributed and modified under GNU GPL version 3 only.
rem This program is provided without warranty. See LICENSE for the full terms.
setlocal DisableDelayedExpansion
set "STEAM_FINDER_SELF=%~f0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -Command "$s=[IO.File]::ReadAllText($env:STEAM_FINDER_SELF,[Text.Encoding]::UTF8);$m='# POWERSHELL'+'-START';$i=$s.IndexOf($m);if($i -lt 0){throw 'Script marker missing'};& ([scriptblock]::Create($s.Substring($i+$m.Length)))"
if errorlevel 1 pause
endlocal
exit /b
# POWERSHELL-START
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
# Use the wide console APIs for interactive CJK text. Redirected streams use UTF-8.
if ([Console]::IsInputRedirected) { [Console]::InputEncoding = [Text.UTF8Encoding]::new($false) }
if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }
try {
    if (-not ('SteamAssetsConsole' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class SteamAssetsConsole {
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int id);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    static extern bool WriteConsoleW(IntPtr handle, string value, int length, out int written, IntPtr reserved);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    static extern bool ReadConsoleW(IntPtr handle, IntPtr value, int capacity, out int read, IntPtr reserved);
    public static bool Write(string value) {
        int count;
        return WriteConsoleW(GetStdHandle(-11), value, value.Length, out count, IntPtr.Zero);
    }
    public static string Read() {
        const int capacity = 4096;
        IntPtr buffer = Marshal.AllocHGlobal(capacity * sizeof(char));
        try {
            int count;
            if (!ReadConsoleW(GetStdHandle(-10), buffer, capacity, out count, IntPtr.Zero)) return null;
            return Marshal.PtrToStringUni(buffer, count).TrimEnd('\r','\n');
        } finally {
            Marshal.FreeHGlobal(buffer);
        }
    }
}
public static class SteamAssetKv {
    public static string ReadString(System.IO.BinaryReader reader, long limit) {
        var bytes = new System.Collections.Generic.List<byte>();
        while (reader.BaseStream.Position < limit) {
            byte value = reader.ReadByte();
            if (value == 0) return Encoding.UTF8.GetString(bytes.ToArray());
            bytes.Add(value);
            if (bytes.Count > 16777216) throw new System.IO.InvalidDataException("VDF string exceeds limit");
        }
        throw new System.IO.InvalidDataException("Unterminated VDF string");
    }

    public static System.Collections.Hashtable ReadObject(System.IO.BinaryReader reader, string[] table, long limit, int depth) {
        if (depth > 80) throw new System.IO.InvalidDataException("VDF nesting exceeds limit");
        var data = new System.Collections.Hashtable(StringComparer.OrdinalIgnoreCase);
        var stream = reader.BaseStream;
        while (stream.Position < limit) {
            int type = reader.ReadByte();
            if (type == 8 || type == 11) return data;
            string key;
            if (table == null) {
                key = ReadString(reader, limit);
            } else {
                if (limit - stream.Position < 4) throw new System.IO.InvalidDataException("Incomplete VDF key index");
                uint index = reader.ReadUInt32();
                if (index >= table.Length) throw new System.IO.InvalidDataException("Invalid VDF key index");
                key = table[index];
            }
            if (type == 0) {
                data[key] = ReadObject(reader, table, limit, depth + 1);
            } else if (type == 1) {
                data[key] = ReadString(reader, limit);
            } else {
                int size;
                switch (type) {
                    case 2: case 3: case 4: case 6: size = 4; break;
                    case 7: case 10: size = 8; break;
                    default: throw new System.IO.InvalidDataException("Unsupported binary VDF value type: " + type);
                }
                if (limit - stream.Position < size) throw new System.IO.InvalidDataException("VDF value exceeds record");
                stream.Position += size;
            }
        }
        throw new System.IO.InvalidDataException("Unterminated VDF object");
    }
}
public static class SteamAssetsMedia {
    static uint Big(byte[] b, int p) {
        return ((uint)b[p] << 24) | ((uint)b[p+1] << 16) | ((uint)b[p+2] << 8) | b[p+3];
    }

    static bool Is(byte[] b, int p, string name) {
        if (p < 0 || p > b.Length-name.Length) return false;
        for (int i=0; i<name.Length; i++) if (b[p+i] != name[i]) return false;
        return true;
    }

    public static void ValidateFile(byte[] b) {
        bool ftyp=false, moov=false, mdat=false;
        for (int p=0; p<b.Length;) {
            if (b.Length-p<8) throw new System.IO.InvalidDataException("Incomplete MP4 box");
            uint length=Big(b,p);
            if (length<8 || length>b.Length-p) throw new System.IO.InvalidDataException("Invalid MP4 box");
            ftyp |= Is(b,p+4,"ftyp"); moov |= Is(b,p+4,"moov"); mdat |= Is(b,p+4,"mdat");
            p+=(int)length;
        }
        if (!ftyp || !moov || !mdat) throw new System.IO.InvalidDataException("Incomplete MP4");
    }

    static int SkipBlocks(byte[] b, int p) {
        while (p<b.Length) {
            int length=b[p++];
            if (length==0) return p;
            if (length>b.Length-p) return -1;
            p+=length;
        }
        return -1;
    }

    public static string Animation(byte[] b) {
        if (b==null || b.Length<16) return null;
        if (b[0]==137 && Is(b,1,"PNG")) {
            int frames=0; bool control=false;
            for (int p=8;p<=b.Length-12;) {
                uint n=Big(b,p);
                if (n>b.Length-p-12) return null;
                if (Is(b,p+4,"acTL") && n==8) control=Big(b,p+8)>1;
                if (Is(b,p+4,"fcTL") && n==26) frames++;
                if (Is(b,p+4,"IEND")) return control && frames>1 ? ".apng" : null;
                p+=12+(int)n;
            }
            return null;
        }
        if (Is(b,0,"GIF87a") || Is(b,0,"GIF89a")) {
            int p=13, frames=0;
            if ((b[10]&128)!=0) p+=3*(2<<(b[10]&7));
            while (p>=0 && p<b.Length) {
                int block=b[p++];
                if (block==0x3b) return frames>1 ? ".gif" : null;
                if (block==0x21 && p<b.Length) { p=SkipBlocks(b,p+1); continue; }
                if (block!=0x2c || b.Length-p<9) return null;
                int packed=b[p+8]; p+=9;
                if ((packed&128)!=0) p+=3*(2<<(packed&7));
                if (p>=b.Length) return null;
                p=SkipBlocks(b,p+1);
                frames++;
            }
            return null;
        }
        if (Is(b,0,"RIFF") && Is(b,8,"WEBP")) {
            int frames=0;
            for (int p=12;p<=b.Length-8;) {
                uint n=(uint)(b[p+4] | (b[p+5]<<8) | (b[p+6]<<16) | (b[p+7]<<24));
                if ((long)n+(n&1)>b.Length-p-8) return null;
                if (Is(b,p,"ANMF") && n>=16) frames++;
                p+=8+(int)n+(int)(n&1);
            }
            return frames>1 ? ".webp" : null;
        }
        return null;
    }
}
public sealed class SteamTrailerMp4 {
    sealed class Box {
        public int Start, Size;
        public string Type;
        public int Body { get { return Start + 8; } }
        public int End { get { return Start + Size; } }
    }

    readonly System.IO.Stream output;
    uint sequence = 1;
    readonly uint videoId, audioId;

    static uint U32(byte[] buffer, int offset) {
        if (offset < 0 || offset > buffer.Length - 4) throw new System.IO.InvalidDataException("Truncated MP4 field");
        return ((uint)buffer[offset] << 24) | ((uint)buffer[offset+1] << 16) | ((uint)buffer[offset+2] << 8) | buffer[offset+3];
    }

    static void Set32(byte[] buffer, int offset, uint value) {
        if (offset < 0 || offset > buffer.Length - 4) throw new System.IO.InvalidDataException("Truncated MP4 field");
        for (int i = 0; i < 4; i++) buffer[offset+i] = (byte)(value >> (24-i*8));
    }

    static System.Collections.Generic.List<Box> Boxes(byte[] buffer, int start, int end) {
        var boxes = new System.Collections.Generic.List<Box>();
        while (start < end) {
            if (end - start < 8) throw new System.IO.InvalidDataException("Incomplete MP4 box header");
            uint size = U32(buffer, start);
            if (size < 8 || size > end - start) throw new System.IO.InvalidDataException("Unsupported or incomplete MP4 box");
            boxes.Add(new Box { Start = start, Size = (int)size, Type = Encoding.ASCII.GetString(buffer, start+4, 4) });
            start += (int)size;
        }
        return boxes;
    }

    static Box One(System.Collections.Generic.List<Box> boxes, string type) {
        var matches = boxes.FindAll(delegate(Box box) { return box.Type == type; });
        if (matches.Count != 1) throw new System.IO.InvalidDataException("Unexpected MP4 box count: " + type);
        return matches[0];
    }

    static Box Child(byte[] buffer, Box parent, string type) {
        return One(Boxes(buffer, parent.Body, parent.End), type);
    }

    static void Write(System.IO.Stream stream, byte[] buffer, Box box) {
        stream.Write(buffer, box.Start, box.Size);
    }

    static void Header(System.IO.Stream stream, string type, int size) {
        var bytes = new byte[8];
        Set32(bytes, 0, (uint)size);
        Encoding.ASCII.GetBytes(type, 0, 4, bytes, 4);
        stream.Write(bytes, 0, bytes.Length);
    }

    static int TrackIdOffset(byte[] buffer, Box trak) {
        var tkhd = Child(buffer, trak, "tkhd");
        int offset = tkhd.Body + (buffer[tkhd.Body] == 1 ? 20 : 12);
        if (offset + 4 > tkhd.End) throw new System.IO.InvalidDataException("Missing MP4 track ID");
        return offset;
    }

    public static void ValidateFile(byte[] buffer) {
        var boxes = Boxes(buffer, 0, buffer.Length);
        One(boxes, "ftyp");
        One(boxes, "moov");
        if (!boxes.Exists(delegate(Box x) { return x.Type == "mdat"; }))
            throw new System.IO.InvalidDataException("MP4 payload missing");
    }

    static void Duration(byte[] data, Box header, int offsetV0, int offsetV1, uint timescale, double length) {
        double units = Math.Ceiling(timescale * length);
        if (units <= 0 || units > UInt32.MaxValue) throw new System.IO.InvalidDataException("Unsupported MP4 duration");
        int offset = header.Body + (data[header.Body] == 1 ? offsetV1 : offsetV0);
        if (data[header.Body] == 1) { Set32(data, offset, 0); offset += 4; }
        if (offset + 4 > header.End) throw new System.IO.InvalidDataException("Missing MP4 duration field");
        Set32(data, offset, (uint)units);
    }

    static uint Timescale(byte[] data, Box header) {
        return U32(data, header.Body + (data[header.Body] == 1 ? 20 : 12));
    }

    static void TrackDuration(byte[] data, Box track, uint movieTimescale, double length) {
        Duration(data, Child(data, track, "tkhd"), 20, 28, movieTimescale, length);
        var mdhd = Child(data, Child(data, track, "mdia"), "mdhd");
        Duration(data, mdhd, 16, 24, Timescale(data, mdhd), length);
    }

    public SteamTrailerMp4(System.IO.Stream output, byte[] video, byte[] audio, double videoSeconds, double audioSeconds) {
        this.output = output;
        var source = Boxes(video, 0, video.Length);
        var vm = One(source, "moov");
        var am = One(Boxes(audio, 0, audio.Length), "moov");
        var mvhd = Child(video, vm, "mvhd");
        var vt = Child(video, vm, "trak");
        var at = Child(audio, am, "trak");
        var vtrex = Child(video, Child(video, vm, "mvex"), "trex");
        var atrex = Child(audio, Child(audio, am, "mvex"), "trex");
        videoId = U32(video, TrackIdOffset(video, vt));
        audioId = U32(audio, TrackIdOffset(audio, at));
        if (videoId != U32(video, vtrex.Body+4) || audioId != U32(audio, atrex.Body+4))
            throw new System.IO.InvalidDataException("Fragmented MP4 track ID mismatch");
        uint scale = Timescale(video, mvhd);
        double movieSeconds = Math.Max(videoSeconds, audioSeconds);
        Duration(video, mvhd, 16, 24, scale, movieSeconds);
        TrackDuration(video, vt, scale, videoSeconds);
        TrackDuration(audio, at, scale, audioSeconds);
        Set32(video, mvhd.End-4, 3);
        Set32(video, TrackIdOffset(video, vt), 1);
        Set32(audio, TrackIdOffset(audio, at), 2);
        Set32(video, vtrex.Body+4, 1);
        Set32(audio, atrex.Body+4, 2);
        var ftyp = One(source, "ftyp");
        Write(output, video, ftyp);
        int mvexSize = 24 + vtrex.Size + atrex.Size;
        Header(output, "moov", 8 + mvhd.Size + vt.Size + at.Size + mvexSize);
        Write(output, video, mvhd);
        Write(output, video, vt);
        Write(output, audio, at);
        Header(output, "mvex", mvexSize);
        Header(output, "mehd", 16);
        var fragmentDuration = new byte[8];
        Set32(fragmentDuration, 4, (uint)Math.Ceiling(scale * movieSeconds));
        output.Write(fragmentDuration, 0, fragmentDuration.Length);
        Write(output, video, vtrex);
        Write(output, audio, atrex);
    }

    public void Append(byte[] segment, bool audio) {
        var boxes = Boxes(segment, 0, segment.Length);
        var moof = One(boxes, "moof");
        var mdat = One(boxes, "mdat");
        if (moof.End != mdat.Start) throw new System.IO.InvalidDataException("Unsupported fragment layout");
        var mfhd = Child(segment, moof, "mfhd");
        var tfhd = Child(segment, Child(segment, moof, "traf"), "tfhd");
        uint flags = U32(segment, tfhd.Body);
        if ((flags & 1) != 0 || U32(segment, tfhd.Body+4) != (audio ? audioId : videoId))
            throw new System.IO.InvalidDataException("Unsupported fragment offsets or track ID");
        Set32(segment, mfhd.Body+4, sequence++);
        Set32(segment, tfhd.Body+4, audio ? 2U : 1U);
        Write(output, segment, moof);
        Write(output, segment, mdat);
    }
}
public sealed class SteamBrowserChunkStream : System.IO.Stream {
    readonly System.IO.Stream target;
    static readonly byte[] newline = { 13, 10 };
    public SteamBrowserChunkStream(System.IO.Stream target) { this.target=target; }
    public override bool CanRead { get { return false; } }
    public override bool CanSeek { get { return false; } }
    public override bool CanWrite { get { return true; } }
    public override long Length { get { throw new NotSupportedException(); } }
    public override long Position { get { throw new NotSupportedException(); } set { throw new NotSupportedException(); } }
    public override int Read(byte[] b,int o,int n) { throw new NotSupportedException(); }
    public override long Seek(long o,System.IO.SeekOrigin where) { throw new NotSupportedException(); }
    public override void SetLength(long n) { throw new NotSupportedException(); }
    public override void Flush() { target.Flush(); }
    public override void Write(byte[] b,int o,int n) {
        if (n==0) return;
        var line=Encoding.ASCII.GetBytes(n.ToString("X",System.Globalization.CultureInfo.InvariantCulture)+"\r\n");
        target.Write(line,0,line.Length);
        target.Write(b,o,n);
        target.Write(newline,0,newline.Length);
    }
    public void Complete() {
        var marker=Encoding.ASCII.GetBytes("0\r\n\r\n");
        target.Write(marker,0,marker.Length);
        target.Flush();
    }
}
"@
    }
    $script:WideConsole=(('SteamAssetsConsole' -as [type]) -and ('SteamAssetKv' -as [type]))
} catch { $script:WideConsole=$false }
try { [Console]::Title='SteamAssetCollector-MUSE v11.0' } catch {}
$script:SteamRoot = $null

function Write-Status([string]$Text) {
    if ($script:IsBrowserWorker) { return }
    # Strip control characters from remote titles and diagnostic text.
    $line=($Text -replace '[\x00-\x1f\x7f]',' ')+[Environment]::NewLine
    if ($script:WideConsole -and -not [Console]::IsOutputRedirected -and [SteamAssetsConsole]::Write($line)) { return }
    [Console]::Write($line)
}

function Read-Answer([string]$Prompt) {
    $promptText=$Prompt+'：'
    if (-not ($script:WideConsole -and -not [Console]::IsOutputRedirected -and [SteamAssetsConsole]::Write($promptText))) {
        [Console]::Write($promptText)
    }
    $line=$null
    if ($script:WideConsole -and -not [Console]::IsInputRedirected) { $line=[SteamAssetsConsole]::Read() }
    if ($null -eq $line) { $line=[Console]::ReadLine() }
    if ($null -eq $line) {
        if ([Console]::IsInputRedirected) { throw [System.IO.EndOfStreamException]::new() }
        return ''
    }
    return $line
}

function Show-Progress([string]$Stage,[int]$Done,[int]$Total,[string]$Detail='',[int]$Every=1) {
    if ($Done -ne 0 -and $Done -ne $Total -and $Done % $Every -ne 0) { return }
    $filled=0
    if ($Total -gt 0) { $filled=[Math]::Min(20,[int][Math]::Floor(20.0*$Done/$Total)) }
    Write-Status ('[{0}{1}] {2} {3}/{4} {5}' -f ('#'*$filled),('-'*(20-$filled)),$Stage,$Done,$Total,$Detail)
}
function Ask-Choice($Prompt, [string[]]$Choices) {
    while ($true) {
        $answer = (Read-Answer $Prompt).Trim()
        if ($Choices -contains $answer) { return $answer }
        Write-Status ('请输入：' + ($Choices -join ' / '))
    }
}
function Valid-Root([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    try {
        $p = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"')).Replace('/','\')
        if ([IO.Path]::GetFileName($p) -ieq 'steam.exe') { $p = [IO.Path]::GetDirectoryName($p) }
        $p = [IO.Path]::GetFullPath($p)
        if ([IO.File]::Exists((Join-Path $p 'steam.exe'))) { return $p }
    } catch {}
}
function Find-Steam {
    Write-Status '[搜索] Steam 运行进程……'
    foreach ($p in @(Get-Process steam -ErrorAction SilentlyContinue)) {
        try { $r = Valid-Root $p.Path; if ($r) { return $r } } catch {}
    }
    Write-Status '[搜索] 注册表……'
    foreach ($key in @('HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam','HKLM:\SOFTWARE\Valve\Steam','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\steam.exe','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\steam.exe')) {
        $v = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
        foreach ($p in @($v.SteamPath,$v.SteamExe,$v.InstallPath,$v.'(default)')) { $r = Valid-Root $p; if ($r) { return $r } }
    }
    Write-Status '[搜索] 开始菜单、桌面快捷方式……'
    try {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($kind in @('StartMenu','CommonStartMenu','DesktopDirectory','CommonDesktopDirectory')) {
            $folder = [Environment]::GetFolderPath($kind)
            if (-not $folder) { continue }
            foreach ($lnk in @(Get-ChildItem -LiteralPath $folder -Filter '*.lnk' -File -Recurse -ErrorAction SilentlyContinue)) {
                try { $t = $shell.CreateShortcut($lnk.FullName).TargetPath; if ([IO.Path]::GetFileName($t) -ieq 'steam.exe') { $r = Valid-Root $t; if ($r) { return $r } } } catch {}
            }
        }
    } catch {}
    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -in @('Fixed','Removable') -and $_.IsReady })
    Write-Status '[搜索] 常见安装路径……'
    foreach ($d in $drives) {
        foreach ($rel in @('Steam','Program Files\Steam','Program Files (x86)\Steam','Apps\Steam','Games\Steam','Software\Steam','Programs\Steam')) {
            $r = Valid-Root (Join-Path $d.Name $rel); if ($r) { return $r }
        }
    }
    Write-Status '[搜索] 常规方式未命中，扫描本地磁盘（跳过目录联接及无权访问目录）……'
    foreach ($d in $drives) {
        Write-Status ('[扫描] ' + $d.Name)
        $stack = New-Object 'System.Collections.Generic.Stack[string]'
        $stack.Push($d.Name)
        while ($stack.Count -gt 0) {
            $p = $stack.Pop(); $r = Valid-Root $p; if ($r) { return $r }
            foreach ($child in @(Get-ChildItem -LiteralPath $p -Directory -Force -ErrorAction SilentlyContinue)) {
                if (-not ($child.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $stack.Push($child.FullName) }
            }
        }
    }
}
function Parse-Input([string]$Text) {
    $s = $Text.Trim().Trim('"').Trim() -replace '^((?:https?://)?store\.steampowered\.com/)points/shop/app/','$1app/'; $raw = ''; $slug = ''
    if ($s -match '^\d+$') { $raw = $s }
    elseif ($s -match '^(?:https?://)?(?:store\.steampowered\.com/app|steamcommunity\.com/(?:app|games))/(\d+)(?:/([^/?#]*))?(?:[/?#].*)?$') {
        $raw = $Matches[1]
        if ($s -match '^(?:https?://)?store\.steampowered\.com/app/\d+/([^/?#]+)') {
            try { $slug = [Uri]::UnescapeDataString($Matches[1]).Replace('_',' ').Trim() } catch {}
        }
    } elseif ($s -match '^steam://(?:run|rungameid|launch|install|uninstall|validate|store)/(\d+)(?:/.*)?$') { $raw = $Matches[1] }
    [uint32]$id = 0
    if (-not [uint32]::TryParse($raw,[ref]$id) -or $id -eq 0) { return }
    return @{ ID=$id; Slug=$slug }
}
# Binary KeyValues: bounded reading, string keys inline (v39/40) or indexed (v41/42).
function Read-ZString($Reader,[long]$Limit) {
    if ($script:WideConsole) { return [SteamAssetKv]::ReadString($Reader,$Limit) }
    $buf = New-Object 'System.Collections.Generic.List[byte]'
    while ($Reader.BaseStream.Position -lt $Limit) {
        $b = $Reader.ReadByte(); if ($b -eq 0) { return [Text.Encoding]::UTF8.GetString($buf.ToArray()) }
        $buf.Add($b)
        if ($buf.Count -gt 16777216) { throw '字符串过长' }
    }
    throw '字符串未正常结束'
}
function Skip-Bytes($Reader,[long]$Length,[long]$Limit) {
    if ($Length -lt 0 -or $Reader.BaseStream.Position + $Length -gt $Limit) { throw '数据越界' }
    $Reader.BaseStream.Position += $Length
}
function Read-KV($Reader,$Table,[long]$Limit,[int]$Depth=0) {
    if ($script:WideConsole) { return [SteamAssetKv]::ReadObject($Reader,$Table,$Limit,$Depth) }
    if ($Depth -gt 80) { throw 'VDF 嵌套过深' }
    $out = @{}
    while ($Reader.BaseStream.Position -lt $Limit) {
        $type = $Reader.ReadByte()
        if ($type -eq 8 -or $type -eq 11) { return $out }
        if ($null -ne $Table) {
            if ($Reader.BaseStream.Position + 4 -gt $Limit) { throw '键索引越界' }
            $i = $Reader.ReadUInt32(); if ($i -ge $Table.Count) { throw '字符串表索引错误' }; $key = $Table[[int]$i]
        } else { $key = Read-ZString $Reader $Limit }
        switch ($type) {
            0 { $out[$key] = Read-KV $Reader $Table $Limit ($Depth+1) }
            1 { $out[$key] = Read-ZString $Reader $Limit }
            2 { Skip-Bytes $Reader 4 $Limit }
            3 { Skip-Bytes $Reader 4 $Limit }
            4 { Skip-Bytes $Reader 4 $Limit }
            6 { Skip-Bytes $Reader 4 $Limit }
            7 { Skip-Bytes $Reader 8 $Limit }
            10 { Skip-Bytes $Reader 8 $Limit }
            default { throw "暂不支持的二进制 VDF 类型：$type" }
        }
    }
    throw 'VDF 块未正常结束'
}
function Read-StringTable($Reader,[uint32]$Count,[long]$Limit) {
    if ($Count -gt 4000000 -or $Count -gt ($Limit-$Reader.BaseStream.Position)) { throw '字符串表数量异常' }
    $list = New-Object 'System.Collections.Generic.List[string]'
    for ($i=0; $i -lt $Count; $i++) { $list.Add((Read-ZString $Reader $Limit)) }
    return ,$list.ToArray()
}
function Read-AppInfoFile([string]$Path,[uint32]$Id) {
    if (-not [IO.File]::Exists($Path)) { return }
    $fs = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    $br = New-Object IO.BinaryReader($fs)
    try {
        $magic = $br.ReadUInt32(); $null = $br.ReadUInt32(); $table = $null
        if ($magic -eq 0x0756442A) {
            $null=$br.ReadUInt32(); $null=$br.ReadUInt32(); $count=$br.ReadUInt32(); $indexSize=$br.ReadUInt32(); $strCount=$br.ReadUInt32(); $strSize=$br.ReadUInt32(); $dataSize=$br.ReadUInt32(); $null=$br.ReadUInt32(); $null=$br.ReadUInt32()
            [long]$indexEnd=44+[long]$indexSize; [long]$dataStart=$indexEnd+[long]$strSize
            if ($dataStart + $dataSize -gt $fs.Length -or $count -gt ($indexSize/16)) { throw '分片头部数据异常' }
            for ($i=0; $i -lt $count; $i++) {
                if ($fs.Position+16 -gt $indexEnd) { throw '分片索引越界' }
                $aid=$br.ReadUInt32(); $offset=$br.ReadUInt32(); $size=$br.ReadUInt32(); $summary=$br.ReadUInt32()
                if ($aid -eq $Id) {
                    if ([long]$offset+$size -gt $dataSize -or $size -lt 21) { throw '应用数据异常' }
                    $fs.Position=$indexEnd; $table=Read-StringTable $br $strCount $dataStart
                    $fs.Position=$dataStart+[long]$offset+20
                    return (Read-KV $br $table ($dataStart+[long]$offset+$size))
                }
                Skip-Bytes $br $summary $indexEnd
            }
            return
        }
        if ($magic -notin @(0x06565527,0x07564427,0x07564428,0x07564429)) { throw ('未知 appinfo 版本：0x{0:X8}' -f $magic) }
        [long]$end=$fs.Length; [long]$start=8
        if ($magic -eq 0x07564429) { $end=$br.ReadInt64(); $start=16; if ($end -lt $start -or $end+4 -gt $fs.Length) { throw '字符串表偏移异常' } }
        while ($fs.Position+4 -le $end) {
            $aid=$br.ReadUInt32(); if ($aid -eq 0) { return }
            $size=$br.ReadUInt32(); [long]$next=$fs.Position+[long]$size
            $meta=40; if ($magic -notin @(0x06565527,0x07564427)) { $meta=60 }
            if ($next -gt $end -or $size -lt $meta) { throw '应用记录长度异常' }
            if ($aid -eq $Id) {
                [long]$payload=$fs.Position+$meta
                if ($magic -eq 0x07564429) { $fs.Position=$end; $n=$br.ReadUInt32(); $table=Read-StringTable $br $n $fs.Length }
                $fs.Position=$payload
                return (Read-KV $br $table $next)
            }
            $fs.Position=$next
        }
    } finally { $br.Dispose(); $fs.Dispose() }
}
function Multiply-Mod32([uint64]$A,[uint64]$B) {
    # Split multiplication to keep intermediate values below signed Int64 limits.
    [uint64]$lo = ($A -band 65535) * ($B -band 65535)
    [uint64]$mid = (($A -shr 16) * ($B -band 65535) + ($A -band 65535) * ($B -shr 16)) -band 65535
    return (($lo + ($mid -shl 16)) -band [uint64]4294967295)
}
function Get-Shard([uint32]$Id) {
    [uint64]$h=$Id
    $h=($h -bxor ($h -shr 16)); $h=Multiply-Mod32 $h 2246822507
    $h=($h -bxor ($h -shr 13)); $h=Multiply-Mod32 $h 3266489909
    $h=($h -bxor ($h -shr 16)); return ('{0:x2}' -f ($h -band 255))
}
function Get-Common([string]$Root,[uint32]$Id) {
    $shard=Get-Shard $Id
    foreach ($path in @((Join-Path $Root "appcache\appinfo\appinfo_$shard.vdf"),(Join-Path $Root 'appcache\appinfo.vdf'))) {
        try {
            $kv=Read-AppInfoFile $path $Id
            if ($kv) {
                if ($kv['appinfo'] -is [hashtable]) { $kv=$kv['appinfo'] }
                if ($kv['common'] -is [hashtable]) { return $kv['common'] }
            }
        } catch { Write-Status ('[提示] 本地数据库解析失败：'+$_.Exception.Message) }
    }
    return @{}
}
function Get-ManifestNames([string]$Root,[uint32]$Id) {
    $libs=@($Root); $vdf=Join-Path $Root 'steamapps\libraryfolders.vdf'
    if ([IO.File]::Exists($vdf)) {
        try {
            $text=[IO.File]::ReadAllText($vdf,[Text.Encoding]::UTF8)
            foreach ($m in [regex]::Matches($text,'(?im)^\s*"path"\s*"((?:\\.|[^"\\])*)"')) { $libs += $m.Groups[1].Value.Replace('\\','\').Replace('\"','"') }
        } catch {}
    }
    foreach ($lib in ($libs | Select-Object -Unique)) {
        try {
            $f=Join-Path $lib "steamapps\appmanifest_$Id.acf"
            if (-not [IO.File]::Exists($f)) { continue }
            $text=[IO.File]::ReadAllText($f,[Text.Encoding]::UTF8)
            foreach ($m in [regex]::Matches($text,'(?im)^\s*"name"\s*"((?:\\.|[^"\\])*)"')) { $m.Groups[1].Value.Replace('\"','"').Replace('\\','\'); break }
        } catch {}
    }
}
function Has-Han([string]$s) { return ($s -match '[\u3400-\u9fff\uf900-\ufaff]') }
function Looks-Chinese([string]$s) { return ((Has-Han $s) -and $s -notmatch '[\u3040-\u30ff\uac00-\ud7af]') }
function Looks-English([string]$s) { return ($s -match '[A-Za-z]' -and $s -notmatch '[\u0370-\u052f\u0590-\u08ff\u0900-\u0dff\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]') }
function Offer-Name($Names,[string]$Value,[string]$Source,[string]$Language='auto') {
    if ([string]::IsNullOrWhiteSpace($Value)) { return }
    $Value=$Value.Trim()
    if (-not $Names.Zh -and ($Language -eq 'zh' -or ($Language -eq 'auto' -and (Looks-Chinese $Value)))) { $Names.Zh=$Value; $Names.ZhSource=$Source }
    elseif (-not $Names.En -and ($Language -eq 'en' -or ($Language -eq 'auto' -and (Looks-English $Value)))) { $Names.En=$Value; $Names.EnSource=$Source }
}
function Find-Names($Common,[string]$Root,$Query) {
    $n=@{Zh='';En='';ZhSource='';EnSource='';Original=[string]$Common['name']}
    $loc=$Common['name_localized']
    if ($loc -is [hashtable]) {
        if ($loc['schinese'] -and (Looks-Chinese ([string]$loc['schinese']))) { Offer-Name $n $loc['schinese'] 'Steam 简体中文字段' 'zh' }
        if ($loc['english'] -and (Looks-English ([string]$loc['english']))) { Offer-Name $n $loc['english'] 'Steam 英文语言字段' 'en' }
    }
    Offer-Name $n $n.Original 'Steam 原始名称（语言推断）'
    foreach ($v in @(Get-ManifestNames $Root $Query.ID)) { if (-not $n.Original) { $n.Original=$v }; Offer-Name $n $v '安装清单（语言推断）' }
    Offer-Name $n $Query.Slug '输入链接名称（未经核实）'
    if (-not $n.Zh -and $loc -is [hashtable] -and (Looks-Chinese ([string]$loc['tchinese']))) { Offer-Name $n $loc['tchinese'] 'Steam 繁体中文字段' 'zh' }
    return $n
}
function Find-Pictures([string]$Cache,[uint32]$Id) {
    $folder=Join-Path $Cache ([string]$Id)
    $files=@(); $ext=@('.jpg','.jpeg','.png','.webp','.gif','.bmp','.ico','.avif','.tif','.tiff','.svg')
    if ([IO.Directory]::Exists($folder)) {
        $stack=New-Object 'System.Collections.Generic.Stack[string]'; $stack.Push($folder)
        while ($stack.Count -gt 0) {
            $p=$stack.Pop()
            foreach ($f in @(Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue)) {
                if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($f.PSIsContainer) { $stack.Push($f.FullName) }
                elseif ($ext -contains $f.Extension.ToLowerInvariant()) { $files += $f }
            }
        }
    }
    if ([IO.Directory]::Exists($Cache)) {
        $files+=@(Get-ChildItem -LiteralPath $Cache -Filter "${Id}_*" -File -ErrorAction SilentlyContinue | Where-Object { ($ext -contains $_.Extension.ToLowerInvariant()) -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
    }
    return @($files | Sort-Object FullName -Unique)
}
function Image-Name($File,[uint32]$Id,$Common) {
    $base=$File.BaseName -replace ('^'+$Id+'_'),' '
    $base=$base.Trim().ToLowerInvariant()
    $lang=''; $hd=''
    if ($base -match '_(schinese|tchinese|english|japanese|koreana|french|german|russian|spanish|latam|brazilian|portuguese|thai|turkish|polish|italian|ukrainian|arabic|vietnamese|indonesian|dutch|swedish|norwegian|danish|finnish|czech|hungarian|romanian|bulgarian|greek|traditionalchinese|simplifiedchinese|sc_schinese)(?=_|$)') {
        $code=$Matches[1]; $langMap=@{schinese='简体中文';tchinese='繁体中文';english='英文';japanese='日文';koreana='韩文';simplifiedchinese='简体中文';sc_schinese='简体中文';traditionalchinese='繁体中文'}
        $lang=$langMap[$code]; if (-not $lang -and $script:Languages) { $lang=$script:Languages[$code] }; if (-not $lang) { $lang=$code }; $lang='_'+$lang; $base=$base -replace ('_'+$code+'(?=_|$)'),' '
    }
    if ($base -match '(?:_2x|@2x|_hd)$') { $hd='_高清'; $base=$base -replace '(?:_2x|@2x|_hd)$','' }
    $base=$base.Replace(' ','')
    $name=switch -Regex ($base) {
        '^(library_600x900|library_capsule|portrait)$' { '竖版封面'; break }
        '^(library_header)$' { '横版封面'; break }
        '^header$' { '商店宣传横图'; break }
        '^library_hero_blur' { '游戏主视角背景_模糊'; break }
        '^(library_hero|hero)$' { '游戏主视角背景'; break }
        '^(library_logo|logo)$' { '游戏标志'; break }
        '^(icon|clienticon|app_icon|client_icon|community_icon|steam_icon)$' { '应用图标'; break }
        '^capsule_(616x353|231x87|184x69|460x215|467x181|374x448|1232x706|920x430)$' { '商店宣传封面_'+$Matches[1]; break }
        '^(page_bg(?:_v\d+)?|background|store_background)$' { '商店背景'; break }
        '^(hero_capsule)$' { '商店主宣传图'; break }
        '^(page_bg_generated.*|page\.bg)$' { '商店背景'; break }
        '^(?:screenshot|ss_)' { '游戏截图_'+$File.BaseName; break }
        default {
            if (($Common['icon'] -and $base -ieq [string]$Common['icon']) -or ($Common['clienticon'] -and $base -ieq [string]$Common['clienticon'])) { '应用图标' }
            else { '其他图片_'+$File.BaseName }
        }
    }
    return ($name+$lang+$hd)
}
function Safe-Name([string]$Name,[int]$Max=120) {
    $s=[regex]::Replace($Name,'[<>:"/\\|?*\x00-\x1f]','_').Trim().TrimEnd('.',' ')
    if (-not $s) { $s='未命名' }
    if ($s.Length -gt $Max) { $s=$s.Substring(0,$Max).TrimEnd('.',' ') }
    if ($s -match '^(?i:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)') { $s='_'+$s }
    return $s
}
function Get-Downloads {
    try {
        $shell=New-Object -ComObject Shell.Application; $f=$shell.NameSpace('shell:Downloads')
        if ($f -and $f.Self.Path -and [IO.Path]::IsPathRooted($f.Self.Path)) { return $f.Self.Path }
    } catch {}
    try {
        $key=Get-Item -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
        $p=$key.GetValue('{374DE290-123F-4565-9164-39C4925E467B}')
        if ($p) { return [Environment]::ExpandEnvironmentVariables($p) }
    } catch {}
    return (Join-Path $env:USERPROFILE 'Downloads')
}
function Open-Original([string]$Cache,[uint32]$Id,$Pictures) {
    $p=Join-Path $Cache ([string]$Id)
    if ([IO.Directory]::Exists($p) -and ($Pictures.Count -eq 0 -or @($Pictures | Where-Object { $_.FullName.StartsWith($p.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) }).Count -gt 0)) { Invoke-Item -LiteralPath $p; Write-Status ('[打开] '+$p); return }
    if ($Pictures.Count -gt 0) { Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $Pictures[0].FullName); Write-Status ('[打开] '+$Cache); return }
    Write-Status '[提示] 原始图片路径不存在。'
}
$script:Cancel=$false
$script:PollKeys=$false
$script:Routes=@()
$script:RouteReady=$false
$script:NetMessages=@{}
$script:OriginFailures=@{}
$script:DirectProxyReported=$false
$script:Languages=[ordered]@{english='英文';schinese='简体中文';tchinese='繁体中文';japanese='日文';koreana='韩文';french='法文';german='德文';spanish='西班牙文';latam='拉美西班牙文';italian='意大利文';russian='俄文';portuguese='葡萄牙文';brazilian='巴西葡萄牙文';polish='波兰文';thai='泰文';turkish='土耳其文';ukrainian='乌克兰文';arabic='阿拉伯文';czech='捷克文';danish='丹麦文';dutch='荷兰文';finnish='芬兰文';greek='希腊文';hungarian='匈牙利文';indonesian='印度尼西亚文';norwegian='挪威文';romanian='罗马尼亚文';swedish='瑞典文';vietnamese='越南文';bulgarian='保加利亚文';sc_schinese='简体中文（蒸汽平台）';korean='韩文'}
# Routes are detected per query. Each HTTPS redirect is checked before sending it.
function Reset-Network {
    foreach ($route in $script:Routes) { if ($route.Client) { $route.Client.Dispose() } }
    $script:RouteReady=$false
    $script:Routes=@()
    $script:NetMessages=@{}
    $script:OriginFailures=@{}
    $script:DirectProxyReported=$false
}

function Init-Routes {
    if ($script:RouteReady) { return }
    Add-Type -AssemblyName System.Net.Http
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $seen=@{}
    try {
        foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='steam.exe' OR Name='steamwebhelper.exe'" -ErrorAction SilentlyContinue)) {
            $match=[regex]::Match([string]$process.CommandLine,'(?i)(?:^|\s)--?proxy-server(?:=|\s+)(?:"([^"]+)"|([^\s]+))')
            if (-not $match.Success) { continue }
            $raw=$match.Groups[1].Value+$match.Groups[2].Value
            if ($raw -match '(?i)(?:^|;)https=([^;]+)') { $raw=$Matches[1] }
            elseif ($raw -match '(?i)(?:^|;)http=([^;]+)') { $raw=$Matches[1] }
            if ($raw -notmatch '^\w+://') { $raw='http://'+$raw }
            $address=$null
            if ([Uri]::TryCreate($raw,[UriKind]::Absolute,[ref]$address) -and $address.Scheme -in @('http','https') -and
                -not $address.UserInfo -and $address.AbsolutePath -eq '/' -and -not $address.Query -and -not $address.Fragment -and
                -not $seen.ContainsKey($address.AbsoluteUri)) {
                $seen[$address.AbsoluteUri]=$true
                $script:Routes+=@{Name="Steam 显式代理 $($seen.Count)";Proxy=[Net.WebProxy]::new($address);Mode='explicit'}
            }
        }
    } catch {}
    if (-not $script:Routes.Count) { Write-Status '[代理] 未发现 Steam 进程公开的显式 HTTP 代理。' }
    try { $script:Routes+=@{Name='Windows 系统代理';Proxy=[Net.WebRequest]::GetSystemWebProxy();Mode='system'} }
    catch { Write-Status ('[代理] 无法读取 Windows 系统代理：'+$_.Exception.GetBaseException().Message) }
    $script:Routes+=@{Name='直连';Proxy=$null;Mode='direct'}
    $script:RouteReady=$true
}

function Check-Cancel {
    if (-not $script:PollKeys -or $script:Cancel -or [Console]::IsInputRedirected) { return $script:Cancel }
    try {
        while ([Console]::KeyAvailable) {
            $key=[Console]::ReadKey($true).Key
            if ($key -in @([ConsoleKey]::Y,[ConsoleKey]::N)) { $script:Cancel=$true; break }
        }
    } catch {}
    return $script:Cancel
}

function Test-SteamUri([Uri]$Uri) {
    return ($Uri.IsAbsoluteUri -and $Uri.Scheme -eq 'https' -and $Uri.IsDefaultPort -and -not $Uri.UserInfo -and
        $Uri.Host -match '^(?:api\.steampowered\.com|store\.steampowered\.com|steamcommunity\.com|[a-z0-9.-]+\.steamstatic\.com|steamcdn-a\.akamaihd\.net)$')
}

function Write-NetOnce([string]$Key,[string]$Message) {
    if (-not $script:NetMessages.ContainsKey($Key)) {
        $script:NetMessages[$Key]=$true
        Write-Status $Message
    }
}

function Get-Net([string]$Url,[int]$MaxBytes=33554432,[int]$TimeoutSeconds=12,[switch]$Head,[switch]$OpenBody) {
    $start=[Uri]$Url
    if (-not (Test-SteamUri $start)) { throw '拒绝非 Steam HTTPS 地址' }
    if (Check-Cancel) { return }
    if ([int]$script:OriginFailures[$start.Host] -ge 3) { return @{Skipped=$true} }
    Init-Routes
    foreach ($route in $script:Routes) {
        if (Check-Cancel) { return }
        $cts=$null; $response=$null; $requestMessage=$null
        try {
            if ($route.Mode -eq 'system' -and ($null -eq $route.Proxy -or $route.Proxy.IsBypassed($start))) {
                if (-not $script:DirectProxyReported) {
                    $script:DirectProxyReported=$true
                    Write-Status '[代理] Windows 系统代理对当前目标未配置或已绕过，继续尝试直连。'
                }
                continue
            }
            Write-NetOnce "$($start.Host)|$($route.Name)|start" "[连接] $($route.Name) → $($start.Host)"
            if (-not $route.Client) {
                $handler=[Net.Http.HttpClientHandler]::new()
                try {
                    $handler.AllowAutoRedirect=$false
                    $handler.UseCookies=$false
                    $handler.UseProxy=($route.Mode -ne 'direct')
                    if ($handler.UseProxy) { $handler.Proxy=$route.Proxy }
                    $handler.AutomaticDecompression=[Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
                    $route.Client=[Net.Http.HttpClient]::new($handler)
                    $route.Client.Timeout=[Threading.Timeout]::InfiniteTimeSpan
                    $route.Client.MaxResponseContentBufferSize=134217728
                } catch {
                    if ($route.Client) { $route.Client.Dispose(); $route.Remove('Client') }
                    else { $handler.Dispose() }
                    throw
                }
            }
            $client=$route.Client
            $cts=[Threading.CancellationTokenSource]::new(1000*$TimeoutSeconds)
            $uri=$start
            for ($redirects=0; $redirects -le 5; $redirects++) {
                if ($Head -or $OpenBody) {
                    $method=[Net.Http.HttpMethod]::Get
                    if ($Head) { $method=[Net.Http.HttpMethod]::Head }
                    $requestMessage=[Net.Http.HttpRequestMessage]::new($method,$uri)
                    try { $task=$client.SendAsync($requestMessage,[Net.Http.HttpCompletionOption]::ResponseHeadersRead,$cts.Token) }
                    catch { $requestMessage.Dispose(); $requestMessage=$null; throw }
                } else { $task=$client.GetAsync($uri,$cts.Token) }
                while (-not $task.IsCompleted) {
                    if (Check-Cancel) { $cts.Cancel(); return }
                    Start-Sleep -Milliseconds 75
                }
                $response=$task.GetAwaiter().GetResult()
                $code=[int]$response.StatusCode
                if ($code -in @(301,302,303,307,308)) {
                    $location=$response.Headers.Location
                    $next=$null
                    if (-not $location -or -not [Uri]::TryCreate($uri,[string]$location,[ref]$next) -or
                        -not (Test-SteamUri $next) -or $redirects -eq 5) { throw "HTTP $code：跳转地址无效或次数超过上限" }
                    Write-NetOnce "$($uri.Host)|$($next.Host)|$code" "[跳转] HTTP $code，$($uri.Host) → $($next.Host)"
                    $response.Dispose(); $response=$null; $uri=$next
                    if ($requestMessage) { $requestMessage.Dispose(); $requestMessage=$null }
                    continue
                }
                if ($code -in @(404,410)) {
                    $script:OriginFailures.Remove($start.Host)
                    return @{Missing=$true;Code=$code}
                }
                if ($code -eq 429) {
                    Write-NetOnce "$($uri.Host)|429" "[限流] $($uri.Host) 返回 HTTP 429，本次查询暂停该站点。"
                    $script:OriginFailures[$start.Host]=3
                    return
                }
                if (-not $response.IsSuccessStatusCode) { throw "HTTP $code $($response.ReasonPhrase)" }
                if ($Head) {
                    $script:OriginFailures.Remove($start.Host)
                    return @{Length=$response.Content.Headers.ContentLength;Url=$uri.AbsoluteUri;Route=$route.Name}
                }
                if ($OpenBody) {
                    $script:OriginFailures.Remove($start.Host)
                    $body=@{Response=$response;Length=$response.Content.Headers.ContentLength;Type=[string]$response.Content.Headers.ContentType.MediaType}
                    $response=$null
                    return $body
                }
                $bytes=$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
                if ($bytes.Length -gt $MaxBytes) { throw "响应超过 $MaxBytes 字节" }
                $script:OriginFailures.Remove($start.Host)
                Write-NetOnce "$($uri.Host)|$($route.Name)|success" "[连接成功] $($route.Name) → $($uri.Host)（HTTP $code）"
                return @{Bytes=$bytes;Type=[string]$response.Content.Headers.ContentType.MediaType;Route=$route.Name}
            }
        } catch {
            $exception=$_.Exception.GetBaseException()
            $message=$exception.Message
            if ($cts -and $cts.IsCancellationRequested) { $message="请求超过 $TimeoutSeconds 秒或被取消" }
            Write-NetOnce "$($start.Host)|$($route.Name)|$message" "[连接失败] $($route.Name) → $($start.Host)：$message"
        } finally {
            if ($response) { $response.Dispose() }
            if ($requestMessage) { $requestMessage.Dispose() }
            if ($cts) { $cts.Dispose() }
        }
    }
    $script:OriginFailures[$start.Host]=[int]$script:OriginFailures[$start.Host]+1
    if ($script:OriginFailures[$start.Host] -eq 3) {
        Write-Status "[连接失败] $($start.Host) 连续失败 3 次，本轮暂缓该站点的剩余请求。"
    }
}

function Get-AssetReply($Job) {
    $reply=Get-Net $Job.Url
    if ((Check-Cancel) -or ($reply -and -not $reply.Skipped)) { return $reply }
    $uri=[Uri]$Job.Url
    if ($uri.Host -eq 'shared.steamstatic.com' -and $uri.AbsolutePath.StartsWith('/store_item_assets/')) {
        $mirror='https://shared.akamai.steamstatic.com'+$uri.PathAndQuery
        Write-NetOnce 'shared-cdn-mirror' '[镜像] Steam 图片主地址连接失败，尝试 Steam 的 Akamai CDN。'
        $alternative=Get-Net $mirror
        if ($alternative -and -not $alternative.Skipped) { return $alternative }
        if (-not $alternative) { return }
    }
    return $reply
}

function Get-NetJson([string]$Url) {
    $reply=Get-Net $Url 8388608
    if ($reply.Missing) { Write-NetOnce "$(([Uri]$Url).Host)|api|$($reply.Code)" "[接口不可用] HTTP $($reply.Code)"; return }
    if (-not $reply -or -not $reply.Bytes) { return }
    try { return ([Text.Encoding]::UTF8.GetString($reply.Bytes) | ConvertFrom-Json) }
    catch {
        $uri=[Uri]$Url
        Write-NetOnce "$($uri.Host)|$($uri.AbsolutePath)|JSON" "[解析失败] $($uri.Host)$($uri.AbsolutePath) 未返回可读的 JSON。"
    }
}
function Get-StoreItem([uint32]$Id,[string]$Lang,[switch]$WithAssets,[switch]$WithTrailers) {
    $data=@{include_best_purchase_option=$false}
    if ($WithTrailers) { $data.include_trailers=$true }
    if ($WithAssets) {
        $data.include_assets=$true
        $data.include_assets_without_overrides=$true
        $data.include_screenshots=$true
    }
    $query=@{ids=@(@{appid=$Id});context=@{language=$Lang;country_code='US'};data_request=$data} | ConvertTo-Json -Depth 6 -Compress
    $reply=Get-NetJson ('https://api.steampowered.com/IStoreBrowseService/GetItems/v1/?input_json='+[Uri]::EscapeDataString($query))
    $item=$reply.response.store_items | Where-Object { $_.appid -eq $Id -and $_.success -eq 1 } | Select-Object -First 1
    if ($item) { return $item }
    if ($reply -and -not (Check-Cancel)) {
        Write-NetOnce "no-store-item-$Id" "[索引不可用] StoreBrowse 未返回 AppID $Id 的有效应用记录。"
    }
}

function Get-AppDetails([uint32]$Id,[string]$Lang) {
    $reply=Get-NetJson "https://store.steampowered.com/api/appdetails?appids=$Id&l=$Lang&cc=US"
    if ($reply) {
        $row=$reply.PSObject.Properties[[string]$Id]
        if ($row -and $row.Value.success) { return $row.Value.data }
        Write-NetOnce "no-app-details-$Id" "[索引不可用] Steam 商店未返回 AppID $Id 的有效应用详情。"
    }
}

function Get-AssetLanguage([string]$Path) {
    $file=[IO.Path]::GetFileNameWithoutExtension(($Path -split '\?',2)[0])
    foreach ($code in @('sc_schinese','simplifiedchinese','traditionalchinese')+@($script:Languages.Keys)) {
        if ($file -match ('_'+[regex]::Escape($code)+'(?=_|$)')) {
            switch ($code) {
                'simplifiedchinese' { return 'schinese' }
                'traditionalchinese' { return 'tchinese' }
                'korean' { return 'koreana' }
                default { return $code }
            }
        }
    }
}

function Add-Asset($Map,[uint32]$Id,[string]$Path,[string]$Lang='',[string]$Kind='',[string]$Stamp='',[string]$Size='',[string]$Url='',[string]$SeenLocale='') {
    if ($Path -notmatch '^(?:[0-9a-fA-F]{40}/)?[A-Za-z0-9_.@-]+\.(?:jpg|jpeg|png|webp|gif|ico|avif|bmp|tif|tiff)$') { return }
    if (-not $Url) {
        $Url="https://shared.steamstatic.com/store_item_assets/steam/apps/$Id/$Path"
        if ($Stamp) { $Url+='?t='+$Stamp }
    }
    $uri=[Uri]$Url
    if (-not (Test-SteamUri $uri)) { return }
    $versioned=$Path -match '^[0-9a-fA-F]{40}/|^ss_[0-9a-fA-F]{40}\.'
    $identity=$uri.AbsoluteUri
    if ($versioned) { $identity=$uri.GetLeftPart([UriPartial]::Path) }
    $explicit=Get-AssetLanguage $Path
    if ($explicit) { $Lang=$explicit }
    if ($Lang -eq 'korean') { $Lang='koreana' }
    if (-not $Map.ContainsKey($identity)) {
        $Map[$identity]=@{Url=$Url;Key=$identity;Path=$Path;Languages=@();SeenLocales=@();Kind=$Kind;Size=$Size;Versioned=$versioned}
    }
    $job=$Map[$identity]
    if ($SeenLocale -and $job.SeenLocales -notcontains $SeenLocale) { $job.SeenLocales+=@($SeenLocale) }
    if ($Lang -and $job.Languages -notcontains $Lang) { $job.Languages+=@($Lang) }
    if (-not $job.Kind -and $Kind) { $job.Kind=$Kind }
    if (-not $job.Size -and $Size) { $job.Size=$Size }
}

function Add-AppIcon($Map,[uint32]$Id,[string]$Hash) {
    if ($Hash -notmatch '^[0-9a-fA-F]{40}$') { return }
    $url="https://cdn.steamstatic.com/steamcommunity/public/images/apps/$Id/$Hash.jpg"
    Add-Asset $Map $Id "$Hash.jpg" '' 'community_icon' '' '' $url
    $Map[$url].Versioned=$true
}

function Add-LocalAssets($Map,[uint32]$Id,$Common) {
    $all=$Common['library_assets_full']
    if ($all -is [hashtable]) {
        foreach ($kind in $all.Keys) {
            $node=$all[$kind]
            if ($node -isnot [hashtable]) { continue }
            foreach ($size in @('image','image2x')) {
                $langs=$node[$size]
                if ($langs -is [hashtable]) {
                    foreach ($lang in $langs.Keys) { Add-Asset $Map $Id ([string]$langs[$lang]) $lang $kind '' $size }
                }
            }
        }
    }
    foreach ($kind in @('small_capsule','header_image','capsule')) {
        $node=$Common[$kind]
        if ($node -is [hashtable]) {
            foreach ($lang in $node.Keys) { Add-Asset $Map $Id ([string]$node[$lang]) $lang $kind }
        }
    }
    foreach ($kind in @('icon','clienticon')) { Add-AppIcon $Map $Id ([string]$Common[$kind]) }
}

function Add-PublishedAsset($Map,[uint32]$Id,[string]$Value,[string]$Kind='') {
    if (-not $Value) { return }
    $pathPattern='(?<file>(?:[a-f0-9]{40}/)?[a-z0-9_.@-]+\.[a-z0-9]{2,5})(?:\?t=(?<stamp>[0-9]+))?$'
    if ($Value -match ("^steam/apps/$Id/"+$pathPattern)) {
        Add-Asset $Map $Id $Matches.file '' $Kind $Matches.stamp
    } elseif ($Value -match ("^https://[a-z0-9.-]+/(?:store_item_assets/)?steam/apps/$Id/"+$pathPattern)) {
        $file=$Matches.file; $stamp=$Matches.stamp
        $uri=[Uri]$Value
        if (-not (Test-SteamUri $uri)) { return }
        if ($uri.AbsolutePath.StartsWith('/store_item_assets/')) { Add-Asset $Map $Id $file '' $Kind $stamp }
        else { Add-Asset $Map $Id $file '' $Kind $stamp '' $Value }
    }
}

function Add-StoreAssets($Map,[uint32]$Id,$Item,[string]$Locale) {
    foreach ($assets in @($Item.assets,$Item.assets_without_overrides)) {
        if (-not $assets) { continue }
        $format=[string]$assets.asset_url_format
        $prefix='steam/apps/'+$Id+'/${FILENAME}'
        if (-not $format) { $format=$prefix }
        if ($format -notmatch ('^'+[regex]::Escape($prefix)+'(?:\?t=(?<stamp>\d+))?$')) {
            Write-NetOnce "unknown-format-$Id" '[解析失败] Steam 返回了未知的资源地址格式。'
            continue
        }
        $stamp=$Matches.stamp
        foreach ($property in $assets.PSObject.Properties) {
            if ($property.Name -in @('asset_url_format','page_background_path') -or $property.Value -isnot [string]) { continue }
            $value=$property.Value
            if ($property.Name -eq 'community_icon' -and $value -match '^[0-9a-f]{40}$') {
                Add-AppIcon $Map $Id $value
                continue
            }
            # The language requested from StoreBrowse can return the default art.
            # Only filename suffixes or an explicit local language entry label a file.
            Add-Asset $Map $Id $value '' $property.Name $stamp -SeenLocale $Locale
        }
    }
    foreach ($screenshot in @($Item.screenshots.all_ages_screenshots)+@($Item.screenshots.mature_content_screenshots)) {
        Add-PublishedAsset $Map $Id ([string]$screenshot.filename) 'screenshot'
    }
}

function Add-DetailAssets($Map,[uint32]$Id,$Detail) {
    Add-PublishedAsset $Map $Id ([string]$Detail.header_image) 'header'
    Add-PublishedAsset $Map $Id ([string]$Detail.capsule_image) 'main_capsule'
    Add-PublishedAsset $Map $Id ([string]$Detail.capsule_imagev5) 'small_capsule'
    Add-PublishedAsset $Map $Id ([string]$Detail.background) 'page_background'
    Add-PublishedAsset $Map $Id ([string]$Detail.background_raw) 'raw_page_background'
    foreach ($shot in @($Detail.screenshots)) { Add-PublishedAsset $Map $Id ([string]$shot.path_full) 'screenshot' }
}

function Get-AssetBase($Job,[uint32]$Id,$Common,[bool]$Several) {
    $stem=[IO.Path]::GetFileNameWithoutExtension($Job.Path)
    $kind=([string]$Job.Kind -replace '_2x$','')
    $base=switch ($kind) {
        'library_capsule' { '竖版封面' }
        'library_header' { '横版封面' }
        'library_hero' { '游戏主视角背景' }
        'library_hero_blur' { '游戏主视角背景_模糊' }
        'library_logo' { '游戏标志' }
        'community_icon' { '应用图标' }
        'header' { '商店宣传横图' }
        'header_image' { '商店宣传横图' }
        'package_header' { '组合包宣传横图' }
        'hero_capsule' { '商店主宣传图' }
        'page_background' { '商店背景' }
        'raw_page_background' { '商店背景_原图' }
        'edition_comparison' { '版本对比图' }
        'screenshot' { '游戏截图_'+$stem }
        default {
            if ($stem -match '^capsule_(\d+x\d+)') { '商店宣传封面_'+$Matches[1] }
            elseif ($kind -in @('main_capsule','small_capsule','capsule')) { '商店宣传封面' }
            else { Image-Name @{BaseName=$stem} $Id $Common }
        }
    }
    if ($stem -match '_alt_assets_(\d+)') { $base+='_宣传版本'+$Matches[1] }
    $codes=@($Job.Languages)
    if ($codes.Count -eq 1 -and $script:Languages.Contains([string]$codes[0]) -and
        ($Several -or (Get-AssetLanguage $Job.Path))) {
        $language=[string]$script:Languages[[string]$codes[0]]
        if ($base -notmatch ('_'+[regex]::Escape($language)+'(?:_高清)?$')) { $base+='_'+$language }
    }
    if (($Job.Size -eq 'image2x' -or $Job.Kind -match '_2x$' -or $stem -match '(?:_2x|@2x|_hd)$') -and
        -not $base.EndsWith('_高清')) { $base+='_高清' }
    return $base
}
function Get-ByteHash([byte[]]$Bytes) { $sha=[Security.Cryptography.SHA256]::Create(); try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','') } finally { $sha.Dispose() } }
function Get-DiskHash([string]$Path) {
    $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        $sha=[Security.Cryptography.SHA256]::Create()
        try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','') }
        finally { $sha.Dispose() }
    } finally { $stream.Dispose() }
}

function Get-ImageExt([byte[]]$Bytes,[string]$Hint) {
    $length=$Bytes.Length
    if ($length -lt 12) { return }
    $head=[Text.Encoding]::ASCII.GetString($Bytes,0,12)
    if ($Bytes[0] -eq 255 -and $Bytes[1] -eq 216 -and $Bytes[2] -eq 255) {
        # JPEGs may carry a small vendor trailer after the end-of-image marker.
        for ($i=$length-2; $i -ge [Math]::Max(2,$length-4096); $i--) {
            if ($Bytes[$i] -eq 255 -and $Bytes[$i+1] -eq 217) { return '.jpg' }
        }
        return
    }
    if ([BitConverter]::ToString($Bytes,0,8) -eq '89-50-4E-47-0D-0A-1A-0A') {
        if ($length -ge 45 -and [BitConverter]::ToString($Bytes,$length-12,12) -eq '00-00-00-00-49-45-4E-44-AE-42-60-82') { return '.png' }
        return
    }
    if ($head.StartsWith('GIF87a') -or $head.StartsWith('GIF89a')) {
        if ($length -ge 14 -and $Bytes[$length-1] -eq 59) { return '.gif' }
        return
    }
    if ($head.StartsWith('RIFF') -and $head.Substring(8,4) -eq 'WEBP') {
        if ($length -ge 20 -and [long][BitConverter]::ToUInt32($Bytes,4)+8 -le $length) { return '.webp' }
        return
    }
    if ($head.StartsWith('BM') -and $length -ge 26 -and [BitConverter]::ToUInt32($Bytes,2) -le $length) { return '.bmp' }
    if ($Bytes[0] -eq 0 -and $Bytes[1] -eq 0 -and $Bytes[2] -eq 1 -and $Bytes[3] -eq 0) {
        $frames=[BitConverter]::ToUInt16($Bytes,4)
        if (-not $frames -or 6+16*$frames -gt $length) { return }
        for ($i=0; $i -lt $frames; $i++) {
            if ([long][BitConverter]::ToUInt32($Bytes,18+16*$i)+[BitConverter]::ToUInt32($Bytes,14+16*$i) -gt $length) { return }
        }
        return '.ico'
    }
    if ($head.Substring(4,4) -eq 'ftyp' -and $head.Substring(8,4) -in @('avif','avis')) { return '.avif' }
    if ([BitConverter]::ToString($Bytes,0,4) -in @('49-49-2A-00','4D-4D-00-2A')) { return '.tif' }
    if ($Hint -ieq '.svg' -and [Text.Encoding]::UTF8.GetString($Bytes,0,[Math]::Min($length,4096)) -match '<svg(?:\s|>)') { return '.svg' }
}

# Optional NTFS source metadata lives on images that the tool exports.
function Read-AssetTag([string]$File) {
    try { Get-Content -LiteralPath $File -Stream 'SteamVisualAsset' -Raw -ErrorAction Stop | ConvertFrom-Json } catch {}
}

function Write-AssetTag([string]$File,[string]$Hash,[string]$Url,[uint32]$Id) {
    if ($script:TagUnsupported) { return }
    try {
        $old=Read-AssetTag $File
        $urls=@($Url)
        if ($old -and $old.hash -eq $Hash -and [string]$old.appid -eq [string]$Id) { $urls+=@($old.urls) }
        $tag=@{appid=$Id;hash=$Hash;urls=@($urls | Where-Object { $_ } | Select-Object -Unique)} | ConvertTo-Json -Compress
        Set-Content -LiteralPath $File -Stream 'SteamVisualAsset' -Value $tag -Encoding UTF8 -ErrorAction Stop
    } catch { $script:TagUnsupported=$true }
}

function Get-Destination($Names,[uint32]$Id,[string]$Downloads) {
    $parts=@($Names.Zh,$Names.En) | Where-Object { $_ } | Select-Object -Unique
    if (-not $parts) {
        if ($Names.Original) { $parts=@($Names.Original) } else { $parts=@("Steam_$Id") }
    }
    $stem=(Safe-Name ($parts -join '_') 100)+'_steam视觉资源'
    $null=[IO.Directory]::CreateDirectory($Downloads)
    $oldFolders=@(Get-ChildItem -LiteralPath $Downloads -Directory -Filter '*_steam视觉资源*' -ErrorAction SilentlyContinue |
        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
        Sort-Object @{Expression={$_.Name -ne $stem}},FullName)
    $owners=@{}
    foreach ($folder in $oldFolders) {
        if (Check-Cancel) { break }
        foreach ($file in @(Get-ExportFiles $folder.FullName)) {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $tag=Read-AssetTag $file.FullName
            if (-not $tag.appid) { continue }
            if ([string]$tag.appid -eq [string]$Id) {
                if ($folder.Name -ne $stem) { Write-Status "[增量] 继续使用此前导出目录：$($folder.FullName)" }
                return $folder.FullName
            }
            $owners[$folder.Name]=$tag.appid
        }
    }
    $name=$stem; $n=1
    while ($true) {
        $path=Join-Path $Downloads $name
        if (-not [IO.File]::Exists($path) -and -not $owners.ContainsKey($name)) {
            if (-not [IO.Directory]::Exists($path) -or
                -not ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                if (Check-Cancel) { return }
                $null=[IO.Directory]::CreateDirectory($path)
                return $path
            }
        }
        $name=$stem+'_'+$Id
        if ($n -gt 1) { $name+='_'+$n }
        $n++
    }
}


function Save-Image([byte[]]$Bytes,[string]$Base,[string]$Ext,[string]$Dest,$Hashes,[uint32]$Id,[string]$Url='') {
    $hash=Get-ByteHash $Bytes
    $stem=Safe-Name $Base 100
    $target=Join-Path $Dest ($stem+$Ext)
    foreach ($pending in $script:PendingFiles) {
        if ($pending.Target -ieq $target) {
            if ($pending.Hash -eq $hash) { return @{Status='same';File=$target} }
            for ($n=2; [IO.File]::Exists($target) -or @($script:PendingFiles | Where-Object { $_.Target -ieq $target }).Count; $n++) {
                $target=Join-Path $Dest ('{0}_{1}{2}' -f $stem,$n,$Ext)
            }
            break
        }
    }
    if ([IO.Directory]::Exists($target)) { throw "目标是目录：$target" }
    if ([IO.File]::Exists($target)) {
        if ((Get-Item -LiteralPath $target -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '目标是链接' }
        if (-not $script:ConflictPolicy) {
            $script:PollKeys=$false
            try { $script:ConflictPolicy=Ask-Choice '发现同名文件，1=整批覆盖 2=相同跳过、不同新增' @('1','2') }
            finally { $script:PollKeys=$true }
        }
        if ($script:ConflictPolicy -eq '2') {
            if ((Get-DiskHash $target) -eq $hash) { return @{Status='same';File=$target} }
            Write-Status ('[内容不同] 保留旧文件并新增：'+[IO.Path]::GetFileName($target))
            for ($n=2; [IO.File]::Exists($target) -or [IO.Directory]::Exists($target); $n++) {
                $target=Join-Path $Dest ('{0}_{1}{2}' -f $stem,$n,$Ext)
            }
        }
    } elseif ($Hashes.ContainsKey($hash)) { return @{Status='same';File=$Hashes[$hash]} }
    $stage=Join-Path $script:StageDir ([Guid]::NewGuid().ToString('N')+$Ext)
    [IO.File]::WriteAllBytes($stage,$Bytes)
    if ((Get-DiskHash $stage) -ne $hash) { throw '临时文件校验失败' }
    $script:PendingFiles.Add(@{Stage=$stage;Target=$target;Hash=$hash;Id=$Id;Url=$Url})
    $Hashes[$hash]=$target
    return @{Status='staged';File=$target}
}

function Commit-StagedFiles {
    foreach ($pending in $script:PendingFiles) {
        try {
            if ([IO.File]::Exists($pending.Target)) {
                if ($script:ConflictPolicy -ne '1') { throw '目标在下载过程中被占用' }
                if ((Get-Item -LiteralPath $pending.Target -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '目标变成了链接' }
                $backup=Join-Path $script:StageDir ([Guid]::NewGuid().ToString('N')+'.backup')
                [IO.File]::Replace($pending.Stage,$pending.Target,$backup)
                [IO.File]::Delete($backup)
                Write-Status ('[覆盖] '+[IO.Path]::GetFileName($pending.Target))
            } else {
                [IO.File]::Move($pending.Stage,$pending.Target)
                Write-Status ('[新增] '+[IO.Path]::GetFileName($pending.Target))
            }
            Write-AssetTag $pending.Target $pending.Hash $pending.Url $pending.Id
        } catch { $script:CommitFailed++; Write-Status ('[写入失败] '+$pending.Target+'：'+$_.Exception.GetBaseException().Message) }
    }
}

function Invoke-DownloadRetries($Failed) {
    if (-not $Failed.Count -or (Check-Cancel)) { return @() }
    $script:PollKeys=$false
    try {
        Write-Status "[失败] $($Failed.Count) 个文件，详见上方。"
        if ((Ask-Choice '是否重试失败文件？Y=是 N=否' @('Y','N')) -eq 'Y') { Reset-Network; return @($Failed) }
        return @()
    } finally { $script:PollKeys=$true }
}

function Add-LegacyLibrary($Map,[uint32]$Id) {
    # Unversioned public aliases can still exist on older listings. Skip types
    # already backed by an index and never guess a localized asset.
    $indexedLanguages=@(foreach ($asset in $Map.Values) { Get-ImageLanguages $asset }) | Select-Object -Unique
    $defaults=[ordered]@{
        library_header='library_header.jpg';library_header_2x='library_header_2x.jpg'
        library_logo='logo.png';library_logo_2x='logo_2x.png'
        library_hero='library_hero.jpg';library_hero_2x='library_hero_2x.jpg'
        library_capsule='library_600x900.jpg';library_capsule_2x='library_600x900_2x.jpg'
    }
    foreach ($kind in $defaults.Keys) {
        $sourceKind=$kind -replace '_2x$',''
        $size='image'; if ($kind.EndsWith('_2x')) { $size='image2x' }
        $exists=$Map.Values | Where-Object {
            $_.Kind -eq $kind -or ($_.Kind -eq $sourceKind -and $_.Size -eq $size)
        } | Select-Object -First 1
        if ($exists) { continue }
        $name=$defaults[$kind]
        Add-Asset $Map $Id $name '' $kind
        if ($sourceKind -notin @('library_header','library_logo')) { continue }
        # The public StoreBrowse response can omit these fields entirely.
        # Try Steam's documented language filename convention only for those gaps.
        foreach ($code in @($indexedLanguages | Where-Object { $_ -notin @('english','korean') })) {
            $localized=$name -replace '(_2x)?(\.[^.]+)$',('_'+$code+'$1$2')
            Add-Asset $Map $Id $localized $code $kind
        }
    }
}
function Get-IndexedAssets([uint32]$Id,$Common,$Counts) {
    $map=@{}
    Add-LocalAssets $map $Id $Common
    $langs=@($script:Languages.Keys | Where-Object { $_ -ne 'korean' })
    Show-Progress '检索 Steam 资源索引' 0 $langs.Count
    $done=0
    foreach ($lang in $langs) {
        if (Check-Cancel) { break }
        if ([int]$script:OriginFailures['api.steampowered.com'] -ge 3 -and
            [int]$script:OriginFailures['store.steampowered.com'] -ge 3) {
            $Counts.IndexSkipped=$langs.Count-$done
            break
        }
        $item=Get-StoreItem $Id $lang -WithAssets
        if (Check-Cancel) { break }
        if ($item -and ($item.assets -or $item.assets_without_overrides)) { Add-StoreAssets $map $Id $item $lang }
        else {
            $detail=Get-AppDetails $Id $lang
            if (Check-Cancel) { break }
            if ($detail) { Add-DetailAssets $map $Id $detail }
            else { $Counts.IndexFailed++ }
        }
        $done++
        Show-Progress '检索 Steam 资源索引' $done $langs.Count "$($script:Languages[$lang]) | 已发现 $($map.Count) 个图片地址" 3
    }
    if (-not (Check-Cancel)) { Add-LegacyLibrary $map $Id }
    return $map
}

function Get-Selection([string]$Text,[int]$Count) {
    $inputValue=$Text.Trim()
    if ($inputValue -notmatch '^[0-9]+(?:\s+[0-9]+)*$') { return }
    $indices=[Collections.Generic.List[int]]::new()
    foreach ($value in ($inputValue -split '\s+')) {
        $number=0
        if (-not [int]::TryParse($value,[ref]$number) -or $number -lt 1 -or $number -gt $Count) { return }
        if (-not $indices.Contains($number-1)) { $indices.Add($number-1) }
    }
    return $indices.ToArray()
}

function Get-LanguageFolder([string[]]$Codes) {
    $values=@($Codes | Where-Object { $_ } | Select-Object -Unique)
    if ($values.Count -ne 1) { return '公开资源' }
    $label=$script:Languages[$values[0]]
    if ($label) { return $label }
    return '公开资源'
}

function Get-ExportFiles([string]$Root,[switch]$PointsOnly) {
    if ($PointsOnly) {
        $folders=@(Get-Item -LiteralPath (Join-Path $Root '点数商店资源') -Force -ErrorAction SilentlyContinue)
    } else {
        $folders=@(Get-Item -LiteralPath $Root -Force -ErrorAction SilentlyContinue)
        $folders+=@(Get-ChildItem -LiteralPath $Root -Directory -Force -ErrorAction SilentlyContinue)
    }
    foreach ($folder in $folders) {
        if ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        Get-ChildItem -LiteralPath $folder.FullName -File -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }
    }
}

function Get-SafeFolder([string]$Root,[string]$Label) {
    $path=Join-Path $Root $Label
    $existing=Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($existing -and (-not $existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "导出子目录不可用：$path"
    }
    return [IO.Directory]::CreateDirectory($path).FullName
}

function Get-ExportIndex([string]$Dest,[uint32]$Id,[switch]$PointsOnly) {
    $hashes=@{}; $known=@{}
    foreach ($file in @(Get-ExportFiles $Dest -PointsOnly:$PointsOnly)) {
        if (Check-Cancel) { break }
        if (-not $PointsOnly -and $file.Directory.Name -eq '点数商店资源') { continue }
        if ($file.Extension -notmatch '^\.(?:jpe?g|png|apng|webp|gif|bmp|ico|avif|tiff?|svg|mp4|webm)$') { continue }
        try {
            $hash=Get-DiskHash $file.FullName
            $hashes[$hash]=$file.FullName
            $tag=Read-AssetTag $file.FullName
            if ($tag -and $tag.hash -eq $hash -and [string]$tag.appid -eq [string]$Id) {
                foreach ($source in @($tag.urls)) {
                    if (-not $source) { continue }
                    $identity=([string]$source).Replace('shared.cloudflare.steamstatic.com/','shared.steamstatic.com/').Replace('cdn.cloudflare.steamstatic.com/','cdn.steamstatic.com/')
                    $known[$identity]=$file.FullName
                }
            }
        } catch { Write-Status "[已有文件读取失败] $($file.Name)：$($_.Exception.GetBaseException().Message)" }
    }
    return @{Hashes=$hashes;Known=$known}
}

function Get-MediaExtension([byte[]]$Bytes,[string]$Hint) {
    if ($Hint -ieq '.mp4') {
        if ($Bytes.Length -lt 24) { return }
        try { [SteamAssetsMedia]::ValidateFile($Bytes); return '.mp4' } catch { return }
    }
    if ($Hint -ieq '.webm') {
        if ($Bytes.Length -gt 16 -and [BitConverter]::ToString($Bytes,0,4) -eq '1A-45-DF-A3' -and
            [Text.Encoding]::ASCII.GetString($Bytes,0,[Math]::Min($Bytes.Length,256)).Contains('webm')) { return '.webm' }
        return
    }
    $ext=Get-ImageExt $Bytes $Hint
    if ($ext -eq '.png' -and $Hint -ieq '.apng') { return '.apng' }
    return $ext
}

function New-PointsJob([uint32]$Id,$Item,[string]$Base,[string[]]$Candidates,[bool]$Animated=$false) {
    $paths=@($Candidates | Where-Object { $_ -match '^[A-Za-z0-9_-][A-Za-z0-9_.-]*\.(?:png|apng|jpe?g|gif|webp|avif|mp4|webm)$' } | Select-Object -Unique)
    if (-not $paths.Count) { return }
    return @{Id=$Id;DefId=$Item.defid;Base=$Base;Path=$paths[0];Candidates=$paths;Animated=$Animated}
}

function Get-PointsItemJobs([uint32]$Id,$Item) {
    $d=$Item.community_item_data
    if (-not $d) { return }
    $types=@{'3'='个人资料背景';'4'='聊天表情';'13'='迷你个人资料背景';'14'='头像框';'15'='动态头像';'11'='贴纸';'8'='游戏个人资料';'12'='聊天特效';'16'='Steam Deck 键盘皮肤';'17'='Steam 启动动画'}
    $type=$types[[string]$Item.community_item_class]
    if (-not $type) { $type='商品类型'+$Item.community_item_class }
    if ($d.animated -and $type -in @('个人资料背景','迷你个人资料背景','头像框','贴纸')) { $type='动态'+$type }
    $title=[string]$d.item_title
    if (-not $title) { $title=[string]$d.item_name }
    if (-not $title) { $title='点数商店商品' }
    $base='{0}_{1}_{2}' -f $type,$title.Trim(':'),$Item.defid
    if ($Item.community_item_class -eq 4) {
        New-PointsJob $Id $Item $base @($d.item_image_large)
        return
    }
    $movies=@($d.PSObject.Properties | Where-Object {
        $_.Name -match '^item_(?:movie|video)' -and $_.Name -notmatch '(?:preview|small|thumb)' -and $_.Value -match '^[A-Za-z0-9_-][A-Za-z0-9_.-]*\.(?:mp4|webm)$'
    })
    if ($movies.Count) {
        foreach ($movie in ($movies | Sort-Object -Property Value -Unique)) { New-PointsJob $Id $Item ($base+'_视频') @($movie.Value) }
        return
    }
    if ($d.animated -or $Item.community_item_class -eq 15) {
        $candidates=@($d.item_image_large,$d.item_image_small)
        $candidates+=@($d.PSObject.Properties | Where-Object {
            $_.Name -match '^item_image' -and $_.Value -match '\.(?:apng|gif|webp|png)$'
        } | ForEach-Object Value)
        # If Steam exposes only a video preview, prefer any real image animation and use it as a fallback.
        $candidates+=@($d.PSObject.Properties | Where-Object {
            $_.Name -match '^item_(?:movie|video)' -and $_.Value -match '\.(?:mp4|webm)$'
        } | ForEach-Object Value)
        $candidate=New-PointsJob $Id $Item ($base+'_动画') $candidates $true
        if ($candidate) { $candidate }
        else { Write-Status "[点数商店] $title 没有公开的动画文件地址。" }
        return
    }
    if ($d.item_image_large) { New-PointsJob $Id $Item $base @($d.item_image_large) }
    elseif ($d.item_image_small) { New-PointsJob $Id $Item $base @($d.item_image_small) }
}

function Export-PointsItem($Job,[string]$Dest,$Index) {
    $unavailable=$false
    foreach ($name in $Job.Candidates) {
        if (Check-Cancel) { return }
        $url="https://shared.steamstatic.com/community_assets/images/items/$($Job.Id)/$name"
        $hint=[IO.Path]::GetExtension($name)
        $versioned=$name -match '^[a-f0-9]{40}\.'
        if ($Job.Animated -and $hint -notin @('.png','.apng','.gif','.webp','.mp4','.webm')) { continue }
        $reply=Get-Net $url 67108864 25
        if (-not $reply.Bytes -and -not (Check-Cancel)) {
            $alternate=Get-Net ($url.Replace('shared.steamstatic.com/','shared.akamai.steamstatic.com/')) 67108864 25
            if ($alternate.Bytes -or -not $reply) { $reply=$alternate }
        }
        if (Check-Cancel) { return }
        if (-not $reply.Bytes) {
            $unavailable=$unavailable -or $reply.Missing -or $reply.Skipped
            continue
        }
        $format=Get-MediaExtension $reply.Bytes $hint
        if ($Job.Animated -and $format -and $format -notin @('.mp4','.webm')) { $format=[SteamAssetsMedia]::Animation($reply.Bytes) }
        if (-not $format) { continue }
        $folder=Get-SafeFolder $Dest '点数商店资源'
        $source=''
        if ($versioned) { $source=$url }
        $saved=Save-Image $reply.Bytes $Job.Base $format $folder $Index.Hashes $Job.Id $source
        if ($saved.Status -in @('new','same') -and $versioned) { $Index.Known[$url]=$saved.File }
        return $saved
    }
    if ($Job.Animated) { throw '公开文件中未验证到动画，已跳过静态图。' }
    if ($unavailable) { throw '点数商店资源未能下载' }
    throw '下载失败或文件格式不符。'
}

function Get-PointsJobs([uint32]$Id) {
    $items=@{}; $cursor=''; $seen=@{}
    do {
        if (Check-Cancel) { return }
        $q=@{appids=@($Id);language='schinese';count=100}
        if ($cursor) { $q.cursor=$cursor }
        $url='https://api.steampowered.com/ILoyaltyRewardsService/QueryRewardItems/v1/?input_json='+[Uri]::EscapeDataString(($q | ConvertTo-Json -Compress))
        $page=(Get-NetJson $url).response
        if (-not $page) {
            if (-not (Check-Cancel)) { Write-Status '[点数商店] 查询失败，无法确认完整商品数。' }
            break
        }
        foreach ($item in @($page.definitions)) {
            if ($item.appid -eq $Id -and $item.defid) { $items[[string]$item.defid]=$item }
        }
        if ($null -ne $page.total_count -and $items.Count -ge [int]$page.total_count) { break }
        $cursor=[string]$page.next_cursor
        if ($cursor -and $seen.ContainsKey($cursor)) { Write-Status '[点数商店] 分页游标重复，仅处理已找到的商品。'; break }
        if ($cursor) { $seen[$cursor]=$true }
    } while ($cursor)
    $live=@($items.Values | Where-Object { $_.active -eq $true } | Sort-Object defid)
    Write-Status "[点数商店] 查到 $($live.Count) 个可用商品。"
    foreach ($item in $live) { Get-PointsItemJobs $Id $item }
}

function Get-TrailerCatalog([uint32]$Id) {
    $found=@{}
    $languages=@($script:Languages.Keys | Where-Object { $_ -notin @('korean','sc_schinese') })
    $done=0
    Show-Progress '查询宣传视频' 0 $languages.Count
    foreach ($code in $languages) {
        if (Check-Cancel) { break }
        $store=Get-StoreItem $Id $code -WithTrailers
        $videos=@($store.trailers.highlights)+@($store.trailers.other_trailers)
        $rows=foreach ($video in $videos) {
            if (-not $video) { continue }
            $entry=@{Title=[string]$video.trailer_name;Id=[string]$video.trailer_id;Group=[string]$video.trailer_base_id;Hls='';Dash=@();Direct=''}
            foreach ($stream in @($video.adaptive_trailers)) {
                if ($stream.encoding -eq 'hls_h264' -and $stream.cdn_path -match ("^$Id/"+'[0-9]+/[a-f0-9]{40}/[0-9]+/hls_264_master\.m3u8$')) {
                    $entry.Hls="https://video.akamai.steamstatic.com/store_trailers/$($stream.cdn_path)"
                } elseif ($stream.encoding -in @('dash_h264','dash_av1') -and
                    $stream.cdn_path -match ("^$Id/"+'[0-9]+/[a-f0-9]{40}/[0-9]+/dash_(?:h264|av1)\.mpd$')) {
                    $entry.Dash+=@("https://video.akamai.steamstatic.com/store_trailers/$($stream.cdn_path)")
                }
            }
            $legacyId=[regex]::Match([string]$video.screenshot_medium,'^(\d+)/').Groups[1].Value
            if ($legacyId) { $entry.LegacyId=$legacyId }
            if ($entry.Hls -or $entry.Dash.Count) { $entry }
        }
        if ($done -lt 2 -and -not (Check-Cancel)) {
            # Older listings may still expose progressive, complete files in appdetails.
            foreach ($movie in (Get-AppDetails $Id $code).movies) {
                if (-not $movie -or [string]$movie.id -in @($rows | ForEach-Object { $_.LegacyId })) { continue }
                $url=@($movie.mp4.max,$movie.webm.max,$movie.mp4.'480',$movie.webm.'480')|Where-Object { $_ }|Select-Object -First 1
                if ($url -and (Test-SteamUri ([Uri]$url)) -and ([Uri]$url).AbsolutePath -match '\.(?:mp4|webm)$') {
                    $rows=@($rows)+@(@{Title=[string]$movie.name;Id=[string]$movie.id;Group=[string]$movie.id;Hls='';Direct=$url;AdvertisedWidth=$movie.width;AdvertisedHeight=$movie.height})
                }
            }
        }
        foreach ($row in @($rows)) {
            if (-not $row) { continue }
            $identity=$row.Hls
            if ($row.Id -and ($row.Hls -or $row.Dash.Count)) { $identity='adaptive:'+$row.Id }
            if (-not $identity) { $identity=([Uri]$row.Direct).AbsolutePath }
            if (-not $found.ContainsKey($identity)) { $row.Locales=@{}; $found[$identity]=$row }
            $found[$identity].Locales[$code]=$row.Title
        }
        $done++
        Show-Progress '查询宣传视频' $done $languages.Count "已发现 $($found.Count) 个版本" 5
        if ([int]$script:OriginFailures['api.steampowered.com'] -ge 3) { break }
    }
    foreach ($row in ($found.Values | Sort-Object @{Expression={$_.Group}},@{Expression={$_.Id}})) {
        $codes=@($row.Locales.Keys)
        $row.Language=''
        # Storefront locale and a title in the matching script provide evidence for
        # a unique localized rendition, not a claim about the spoken audio track.
        if ($row.Locales.ContainsKey('schinese') -and -not $row.Locales.ContainsKey('english') -and
            (Looks-Chinese $row.Locales['schinese'])) { $row.Language='schinese'; $row.Title=$row.Locales['schinese'] }
        elseif ($row.Locales.ContainsKey('english') -and (Looks-English $row.Locales['english'])) {
            $row.Language='english'; $row.Title=$row.Locales['english']
        } elseif ($codes.Count -eq 1 -and $codes[0] -notin @('english','schinese')) {
            $row.Language=$codes[0]
        }
        $row
    }
}

function Get-HlsUri([Uri]$Parent,[string]$Path) {
    if ($Path -notmatch '^[a-zA-Z0-9_.-]+(?:/[a-zA-Z0-9_.-]+)*$' -or $Path -match '(^|/)\.\.?(/|$)') { throw '视频清单包含非标准路径' }
    $link=[Uri]::new($Parent,$Path)
    if (-not (Test-SteamUri $link) -or $link.Host -ne $Parent.Host) { throw '视频分段地址无效' }
    return $link
}

function Read-HlsText([Uri]$Uri) {
    $r=Get-Net $Uri.AbsoluteUri 2097152
    if (Check-Cancel) { return }
    if (-not $r.Bytes) { throw '无法读取视频播放清单' }
    $lines=[Text.Encoding]::UTF8.GetString($r.Bytes) -split '\r?\n'
    if ($lines[0].Trim([char]0xFEFF).Trim() -ne '#EXTM3U') { throw 'Steam 返回了无效的播放清单' }
    return $lines
}

function Read-HlsTrack([Uri]$Uri) {
    $lines=@(Read-HlsText $Uri)
    if (Check-Cancel) { return }
    if ($lines -notcontains '#EXT-X-ENDLIST' -or @($lines | Where-Object { $_ -match '^#EXT-X-(?:KEY|BYTERANGE|DISCONTINUITY)' }).Count) {
        throw '此宣传视频的播放清单格式暂不支持'
    }
    $init=$null; $segments=[Collections.Generic.List[Uri]]::new(); $length=0.0
    foreach ($line in $lines) {
        if ($line -match '^#EXT-X-MAP:URI="([^"]+)"\s*$') { $init=Get-HlsUri $Uri $Matches[1] }
        elseif ($line -match '^#EXTINF:(\d+(?:\.\d+)?)') {
            $length+=[double]::Parse($Matches[1],[Globalization.CultureInfo]::InvariantCulture)
        }
        elseif ($line.Trim() -and -not $line.StartsWith('#')) { $segments.Add((Get-HlsUri $Uri $line.Trim())) }
    }
    if (-not $init -or -not $segments.Count -or $length -le 0) { throw '播放清单缺少初始化或视频分段' }
    return @{Init=$init;Segments=$segments;Duration=$length}
}

function Sort-Trailers($Rows) {
    $priority=@('schinese','english')+@($script:Languages.Keys | Where-Object { $_ -notin @('schinese') })
    $Rows | Sort-Object @{Expression={
        $rank=[array]::IndexOf($priority,[string]$_.Language)
        if ($rank -lt 0) { $priority.Count } else { $rank }
    }},@{Expression={$_.Title}},@{Expression={$_.Id}}
}

function Get-AspectRatio([int]$Width,[int]$Height) {
    if ($Width -le 0 -or $Height -le 0) { return '未知' }
    $a=$Width; $b=$Height
    while ($b) { $remainder=$a % $b; $a=$b; $b=$remainder }
    return ('{0}:{1}' -f [int]($Width/$a),[int]($Height/$a))
}

function Get-HlsVariant([Uri]$Uri) {
    $lines=@(Read-HlsText $Uri)
    if (Check-Cancel) { return }
    $audio=@{}; $variants=@()
    for ($i=0; $i -lt $lines.Count; $i++) {
        $line=$lines[$i]
        if ($line -match '^#EXT-X-MEDIA:TYPE=AUDIO,') {
            $group=[regex]::Match($line,'(?:^|,)GROUP-ID="([^"]+)"').Groups[1].Value
            $file=[regex]::Match($line,'(?:^|,)URI="([^"]+)"').Groups[1].Value
            if ($group -and $file -and (-not $audio.ContainsKey($group) -or $line -match 'DEFAULT=YES')) { $audio[$group]=Get-HlsUri $Uri $file }
        }
        if ($line -notmatch '^#EXT-X-STREAM-INF:' -or $i+1 -ge $lines.Count) { continue }
        $resolution=[regex]::Match($line,'RESOLUTION=(\d+)x(\d+)')
        $group=[regex]::Match($line,'(?:^|,)AUDIO="([^"]+)"').Groups[1].Value
        $rate=[regex]::Match($line,'AVERAGE-BANDWIDTH=(\d+)').Groups[1].Value
        if (-not $rate) { $rate=[regex]::Match($line,'(?:^#EXT-X-STREAM-INF:|,)BANDWIDTH=(\d+)').Groups[1].Value }
        if ($resolution.Success -and $lines[$i+1].Trim() -and -not $lines[$i+1].StartsWith('#')) {
            $variants+=@{Width=[int]$resolution.Groups[1].Value;Height=[int]$resolution.Groups[2].Value;Rate=[long]$rate;
                Group=$group;Video=(Get-HlsUri $Uri $lines[$i+1].Trim())}
        }
    }
    $variant=$variants | Where-Object { -not $_.Group -or $audio.ContainsKey($_.Group) } |
        Sort-Object @{Expression={[long]$_.Width*$_.Height};Descending=$true},@{Expression={$_.Rate};Descending=$true} | Select-Object -First 1
    if (-not $variant) { return }
    if ($variant.Group) { $variant.Audio=$audio[$variant.Group] }
    return $variant
}

function Set-TrailerDetails($Job) {
    $Job.Width=0; $Job.Height=0; $Job.Bytes=0; $Job.Estimated=$false
    if ($Job.Direct) {
        $Job.Width=[int]$Job.AdvertisedWidth; $Job.Height=[int]$Job.AdvertisedHeight
        $response=Get-Net $Job.Direct 1 6 -Head
        if ($response.Length -gt 0) { $Job.Bytes=$response.Length }
        if ($response.Url) { $Job.Direct=$response.Url }
        return
    }
    $best=$null
    if ($Job.Hls) {
        try {
            $best=Get-HlsVariant ([Uri]$Job.Hls)
            if ($best) {
                $track=Read-HlsTrack $best.Video
                $best.Duration=$track.Duration
            }
        } catch { $best=$null }
    }
    foreach ($manifest in @($Job.Dash | Sort-Object @{Expression={$_ -notmatch 'dash_h264\.mpd'}})) {
        if (Check-Cancel) { return }
        try {
            $candidate=Read-DashVariant ([Uri]$manifest)
            if ($candidate -and (-not $best -or [long]$candidate.Width*$candidate.Height -gt [long]$best.Width*$best.Height)) { $best=$candidate }
        } catch { continue }
    }
    if (-not $best) { return }
    $Job.Width=$best.Width; $Job.Height=$best.Height
    if ($best.Video) { $Job.VideoPlaylist=$best.Video.AbsoluteUri }
    if ($best.Audio) { $Job.AudioPlaylist=$best.Audio.AbsoluteUri }
    if ($best.DashVideo) { $Job.DashVideo=$best.DashVideo; $Job.DashAudio=$best.DashAudio }
    if ($best.Duration -gt 0 -and $best.Rate -gt 0) {
        $Job.Bytes=[long]($best.Duration*$best.Rate/8.0)
        $Job.Estimated=$true
    }
}

function Read-DashVariant([Uri]$Uri) {
    $reply=Get-Net $Uri.AbsoluteUri 2097152
    if (-not $reply.Bytes) { return }
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver=$null
    $reader=[Xml.XmlReader]::Create([IO.MemoryStream]::new([byte[]]$reply.Bytes),$settings)
    $doc=[Xml.XmlDocument]::new()
    $doc.XmlResolver=$null
    try { $doc.Load($reader) } finally { $reader.Dispose() }
    $mpd=$doc.DocumentElement
    if ($mpd.LocalName -ne 'MPD' -or $mpd.GetAttribute('type') -ne 'static') { return }
    $periods=$mpd.SelectNodes('./*[local-name()="Period"]')
    if ($periods.Count -ne 1 -or $mpd.SelectSingleNode('.//*[local-name()="ContentProtection" or local-name()="BaseURL"]')) { return }
    $duration=[Xml.XmlConvert]::ToTimeSpan($mpd.GetAttribute('mediaPresentationDuration')).TotalSeconds
    $videos=@(); $sounds=@()
    foreach ($a in $periods[0].SelectNodes('./*[local-name()="AdaptationSet"]')) {
        $kind=$a.GetAttribute('contentType')
        if ($kind -notin @('audio','video')) { continue }
        foreach ($rep in $a.SelectNodes('./*[local-name()="Representation"]')) {
            $id=$rep.GetAttribute('id')
            if ($id -notmatch '^[A-Za-z0-9_-]+$') { continue }
            $template=$rep.SelectSingleNode('./*[local-name()="SegmentTemplate"]')
            if (-not $template) { $template=$a.SelectSingleNode('./*[local-name()="SegmentTemplate"]') }
            if (-not $template) { continue }
            $scale=[double]$template.GetAttribute('timescale')
            $len=[double]$template.GetAttribute('duration')
            if ($scale -le 0 -or $len -le 0) { continue }
            $count=[int][Math]::Ceiling($duration*$scale/$len)
            if ($count -lt 1 -or $count -gt 20000) { continue }
            $start=1
            if ($template.HasAttribute('startNumber')) { $start=[int]$template.GetAttribute('startNumber') }
            $init=$template.GetAttribute('initialization').Replace('$RepresentationID$',$id)
            $media=$template.GetAttribute('media').Replace('$RepresentationID$',$id)
            if ($media -notmatch '\$Number(?:%0([1-9])d)?\$') { continue }
            $number=$Matches[0]; $digits=0
            if ($Matches[1]) { $digits=[int]$Matches[1] }
            $first=$media.Replace($number,$start.ToString("D$digits"))
            $entry=@{Base=$Uri.AbsoluteUri;Init=(Get-HlsUri $Uri $init).AbsoluteUri;Media=$media;Number=$number;Digits=$digits;
                Start=$start;Count=$count;Duration=$duration;Width=[int]$rep.GetAttribute('width');Height=[int]$rep.GetAttribute('height');Rate=[long]$rep.GetAttribute('bandwidth')}
            $null=Get-HlsUri $Uri $first
            if ($kind -eq 'video' -and $entry.Width -gt 0 -and $entry.Height -gt 0) { $videos+=,$entry }
            elseif ($kind -eq 'audio') { $sounds+=,$entry }
        }
    }
    $video=$videos | Sort-Object @{Expression={[long]$_.Width*$_.Height};Descending=$true},@{Expression={$_.Rate};Descending=$true}|Select-Object -First 1
    if (-not $video) { return }
    $audio=$sounds | Sort-Object @{Expression={$_.Rate};Descending=$true}|Select-Object -First 1
    return @{Width=$video.Width;Height=$video.Height;Rate=($video.Rate+$audio.Rate);Duration=$duration;DashVideo=$video;DashAudio=$audio}
}

function Expand-DashTrack($Track) {
    $uris=[Collections.Generic.List[Uri]]::new()
    for($i=0;$i -lt $Track.Count;$i++){
        $part=$Track.Media.Replace([string]$Track.Number,([int]$Track.Start+$i).ToString('D'+$Track.Digits))
        $uris.Add((Get-HlsUri ([Uri]$Track.Base) $part))
    }
    return @{Init=[Uri]$Track.Init;Segments=$uris;Duration=$Track.Duration}
}

function Get-TrailerPart([Uri]$Uri) {
    $res=Get-Net $Uri.AbsoluteUri 67108864 35
    if (-not $res.Bytes -and $Uri.Host -eq 'video.akamai.steamstatic.com') {
        $res=Get-Net ('https://video.fastly.steamstatic.com'+$Uri.PathAndQuery) 67108864 35
    }
    if (-not $res.Bytes) { throw "无法读取宣传视频片段 $([IO.Path]::GetFileName($Uri.AbsolutePath))" }
    return ,$res.Bytes
}

function Copy-TrailerToBrowser($Plan,[IO.Stream]$Output) {
    if ($Plan.Direct) {
        $reply=Get-Net $Plan.Direct 1 15 -OpenBody
        if (-not $reply.Response) { throw '无法访问视频文件。' }
        try {
            if ($reply.Type -notmatch '^(video/|application/octet-stream$)') { throw 'Steam 未返回视频。' }
            $inputStream=$reply.Response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
            $buffer=[byte[]]::new(65536); $copied=0L
            while ($true) {
                $read=$inputStream.ReadAsync($buffer,0,$buffer.Length)
                if (-not $read.Wait(35000)) { throw '视频读取超时。' }
                $n=$read.GetAwaiter().GetResult()
                if (-not $n) { break }
                $Output.Write($buffer,0,$n); $copied+=$n
            }
            if (-not $copied -or ($reply.Length -gt 0 -and $copied -ne $reply.Length)) { throw '视频传输不完整。' }
        } finally { $reply.Response.Dispose() }
        return
    }
    $video=$null; $audio=$null
    if ($Plan.DashVideo) {
        $video=Expand-DashTrack $Plan.DashVideo
        if ($Plan.DashAudio) { $audio=Expand-DashTrack $Plan.DashAudio }
    } else {
        $video=Read-HlsTrack ([Uri]$Plan.VideoPlaylist)
        if ($Plan.AudioPlaylist) { $audio=Read-HlsTrack ([Uri]$Plan.AudioPlaylist) }
    }
    $vi=Get-TrailerPart $video.Init
    if (-not $audio) {
        $Output.Write($vi,0,$vi.Length)
        $partNumber=0
        foreach ($segment in $video.Segments) {
            if (Check-Cancel) { throw '用户提前结束。' }
            $part=Get-TrailerPart $segment
            $Output.Write($part,0,$part.Length)
            $partNumber++
            if (-not $script:IsBrowserWorker) { Show-Progress '宣传视频下载' $partNumber $video.Segments.Count '' 5 }
        }
        return
    }
    $ai=Get-TrailerPart $audio.Init
    $mux=[SteamTrailerMp4]::new($Output,$vi,$ai,$video.Duration,$audio.Duration)
    $count=[Math]::Max($video.Segments.Count,$audio.Segments.Count)
    for($i=0;$i -lt $count;$i++) {
        if (Check-Cancel) { throw '用户提前结束。' }
        if ($i -lt $video.Segments.Count) { $mux.Append((Get-TrailerPart $video.Segments[$i]),$false) }
        if ($i -lt $audio.Segments.Count) { $mux.Append((Get-TrailerPart $audio.Segments[$i]),$true) }
        if (-not $script:IsBrowserWorker) { Show-Progress '宣传视频下载' ($i+1) $count '' 5 }
    }
}

function Read-BrowserRequest([IO.Stream]$Stream) {
    $bytes=[Collections.Generic.List[byte]]::new()
    for($i=0;$i -lt 8192;$i++) {
        $value=$Stream.ReadByte()
        if($value -lt 0){return}
        $bytes.Add([byte]$value)
        $n=$bytes.Count
        if($n -ge 4 -and $bytes[$n-4] -eq 13 -and $bytes[$n-3] -eq 10 -and $bytes[$n-2] -eq 13 -and $bytes[$n-1] -eq 10){
            return (([Text.Encoding]::ASCII.GetString($bytes.ToArray()) -split '\r\n',2)[0])
        }
    }
}

function Write-BrowserHeader([IO.Stream]$Stream,[string[]]$Lines) {
    $end=[string][char]13+[char]10
    $data=[Text.Encoding]::ASCII.GetBytes(($Lines -join $end)+$end+$end)
    $Stream.Write($data,0,$data.Length)
}

function Invoke-BrowserDownloadWorker($TaskInfo,$Ready) {
    if ([string]$TaskInfo.Token -notmatch '^[a-f0-9]{32}$') { throw '下载交接参数无效。' }
    $listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    $listener.Server.ExclusiveAddressUse=$true
    $token=[string]$TaskInfo.Token
    try {
        $listener.Start()
        $Ready.SetResult(([Net.IPEndPoint]$listener.LocalEndpoint).Port)
        $clock=[Diagnostics.Stopwatch]::StartNew()
        while ($clock.Elapsed.TotalSeconds -lt 120) {
            if (-not $listener.Pending()) { Start-Sleep -Milliseconds 75; continue }
            $connection=$listener.AcceptTcpClient()
            try {
                $connection.ReceiveTimeout=1200
                $connection.SendTimeout=30000
                $stream=$connection.GetStream()
                $request=Read-BrowserRequest $stream
                if ($request -notmatch "^GET /$token HTTP/1\.[01]$") {
                    Write-BrowserHeader $stream @('HTTP/1.1 404 Not Found','Content-Length: 0','Connection: close')
                    continue
                }
                $ext=[IO.Path]::GetExtension([string]$TaskInfo.File)
                if ($ext -notin @('.mp4','.webm')) { throw '视频附件扩展名无效。' }
                $name=[Uri]::EscapeDataString([IO.Path]::GetFileName([string]$TaskInfo.File))
                Write-BrowserHeader $stream @(
                    'HTTP/1.1 200 OK','Content-Type: application/octet-stream','Transfer-Encoding: chunked','Connection: close',
                    'Cache-Control: no-store','X-Content-Type-Options: nosniff',
                    ('Content-Disposition: attachment; filename="SteamTrailer'+$ext+'"; filename*=UTF-8'''''+$name)
                )
                $body=[SteamBrowserChunkStream]::new($stream)
                Copy-TrailerToBrowser $TaskInfo.Plan $body
                $body.Complete()
                return
            } catch [IO.IOException] {
                # An aborted transfer closes without the terminating HTTP chunk.
                if ($request -match "^GET /$token HTTP/1\.[01]$") { return }
            } finally { $connection.Dispose() }
        }
    } finally { $listener.Stop(); Reset-Network }
}

function Clear-BrowserDownloads {
    $active=@()
    foreach ($download in $script:BrowserDownloads) {
        if ($download.Handle.IsCompleted) {
            try { $null=$download.Pipeline.EndInvoke($download.Handle) } catch {}
            $download.Pipeline.Dispose()
        } else { $active+=,$download }
    }
    $script:BrowserDownloads=$active
}

function Start-BrowserDownload($Plan,[string]$File) {
    Clear-BrowserDownloads
    if (-not $env:STEAM_FINDER_SELF) { throw '找不到单文件脚本路径。' }
    if (-not $script:BrowserWorkerSource) {
        $full=[IO.File]::ReadAllText($env:STEAM_FINDER_SELF,[Text.Encoding]::UTF8)
        $marker='# POWERSHELL'+'-START'
        $offset=$full.IndexOf($marker,[StringComparison]::Ordinal)
        if ($offset -lt 0) { throw '找不到视频后台模块。' }
        $body=$full.Substring($offset+$marker.Length)
        $end=$body.IndexOf(([string][char]10+"Write-Status "+[char]39+("="*48)+[char]39),[StringComparison]::Ordinal)
        if ($end -lt 0) { throw '找不到视频后台模块。' }
        $script:BrowserWorkerSource='param($DownloadTask,$Ready)'+[Environment]::NewLine+
            $body.Substring(0,$end)+[Environment]::NewLine+
            '$script:IsBrowserWorker=$true; try { Invoke-BrowserDownloadWorker $DownloadTask $Ready } catch { $null=$Ready.TrySetException($_.Exception) }'
    }
    $token=[Guid]::NewGuid().ToString('N')
    $task=@{Token=$token;File=$File;Plan=$Plan}
    $ready=[Threading.Tasks.TaskCompletionSource[int]]::new()
    $pipeline=[PowerShell]::Create()
    try {
        $null=$pipeline.AddScript($script:BrowserWorkerSource).AddArgument($task).AddArgument($ready)
        $running=$pipeline.BeginInvoke()
        if (-not $ready.Task.Wait(10000)) { throw '视频后台交接启动超时。' }
        $port=$ready.Task.GetAwaiter().GetResult()
        Start-Process "http://127.0.0.1:$port/$token"
        $script:BrowserDownloads+=,@{Pipeline=$pipeline;Handle=$running}
    } catch {
        $pipeline.Dispose()
        throw
    }
}

function Save-CommandTrailer($Movie,$Names,[uint32]$Id) {
    $dest=Get-Destination $Names $Id (Get-Downloads)
    $label='语言未知'
    if ($Movie.Language) { $label=Get-LanguageFolder @($Movie.Language) }
    $folder=Get-SafeFolder $dest $label
    $index=Get-ExportIndex $dest $Id
    $ext='.mp4'
    if ($Movie.Direct) { $ext=[IO.Path]::GetExtension(([Uri]$Movie.Direct).AbsolutePath).ToLowerInvariant() }
    $base=Safe-Name ('宣传视频_'+$Movie.Title+'_'+$Movie.Id) 100
    if (-not $script:VideoStageDir) {
        $stageRoot=Join-Path (Get-Downloads) ([IO.Path]::GetFileName($dest)+'_正在下载')
        $existing=Get-Item -LiteralPath $stageRoot -Force -ErrorAction SilentlyContinue
        if ($existing -and (-not $existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint))) { throw '临时目录不可用。' }
        [void][IO.Directory]::CreateDirectory($stageRoot)
        $script:VideoStageRoot=$stageRoot
        $script:VideoStageDir=Join-Path $stageRoot ([Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($script:VideoStageDir)
    }
    $stage=Join-Path $script:VideoStageDir ([Guid]::NewGuid().ToString('N')+'.part')
    $stream=$null
    try {
        $script:Cancel=$false
        $script:PollKeys=$true
        Write-Status '[下载] 按 Y 或 N 可提前结束。'
        $stream=[IO.File]::Open($stage,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        $plan=@{Direct=$Movie.Direct;VideoPlaylist=$Movie.VideoPlaylist;AudioPlaylist=$Movie.AudioPlaylist;DashVideo=$Movie.DashVideo;DashAudio=$Movie.DashAudio}
        Copy-TrailerToBrowser $plan $stream
        $stream.Dispose(); $stream=$null
        if (Check-Cancel) { Write-Status '[已取消]'; return $false }
        $hash=Get-DiskHash $stage
        $target=Join-Path $folder ($base+$ext)
        if ([IO.Directory]::Exists($target)) { throw '同名目标是文件夹。' }
        if ([IO.File]::Exists($target)) {
            if ((Get-Item -LiteralPath $target -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '同名目标是链接。' }
            if (-not $script:ConflictPolicy) {
                $script:PollKeys=$false
                try { $script:ConflictPolicy=Ask-Choice '发现同名文件，1=整批覆盖 2=相同跳过、不同新增' @('1','2') }
                finally { $script:PollKeys=$true }
            }
            if ($script:ConflictPolicy -eq '2') {
                if ((Get-DiskHash $target) -eq $hash) { Write-Status '[已有] 视频内容相同。'; return $true }
                Write-Status ('[内容不同] 保留旧文件并新增：'+[IO.Path]::GetFileName($target))
                for ($n=2; [IO.File]::Exists($target) -or [IO.Directory]::Exists($target); $n++) { $target=Join-Path $folder ('{0}_{1}{2}' -f $base,$n,$ext) }
            }
        } elseif ($index.Hashes.ContainsKey($hash)) { Write-Status '[已有] 视频内容相同。'; return $true }
        foreach ($pending in $script:PendingFiles) {
            if ($pending.Target -ieq $target) {
                if ($pending.Hash -eq $hash) { return $true }
                for ($n=2; [IO.File]::Exists($target) -or @($script:PendingFiles | Where-Object { $_.Target -ieq $target }).Count; $n++) { $target=Join-Path $folder ('{0}_{1}{2}' -f $base,$n,$ext) }
                break
            }
        }
        $script:PendingFiles.Add(@{Stage=$stage;Target=$target;Hash=$hash;Id=$Id;Url=[string]$Movie.Hls})
        $stage=$null
        Write-Status ('[已下载待提交] '+$target)
        return $true
    } catch { Write-Status ('[下载失败] '+$_.Exception.GetBaseException().Message); return $false }
    finally {
        $script:PollKeys=$false
        if ($stream) { $stream.Dispose() }
        if ($stage -and [IO.File]::Exists($stage)) { [IO.File]::Delete($stage) }
    }
}

function Open-VideoLink([string]$Url) {
    $uri=[Uri]$Url
    if (-not (Test-SteamUri $uri)) { throw '视频地址不是 Steam HTTPS 地址。' }
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$uri.AbsoluteUri
    $info.UseShellExecute=$true
    $null=[Diagnostics.Process]::Start($info)
}

function Send-TrailersToBrowser($Names,[uint32]$Id) {
    $script:Cancel=$false; $script:PollKeys=$true
    $script:ConflictPolicy=''; $script:CommitFailed=0
    $script:PendingFiles=[Collections.Generic.List[object]]::new()
    $script:VideoStageDir=$null; $script:VideoStageRoot=$null
    $failed=[Collections.Generic.List[object]]::new()
    try {
        $catalog=@(Sort-Trailers @(Get-TrailerCatalog $Id))
        if (Check-Cancel) { return }
        $done=0
        Show-Progress '查询最高画质' 0 $catalog.Count
        foreach ($movie in $catalog) {
            if (Check-Cancel) { return }
            Set-TrailerDetails $movie
            Show-Progress '查询最高画质' (++$done) $catalog.Count '' 4
        }
    } finally { $script:PollKeys=$false }
    $available=@($catalog|Where-Object { $_.Direct -or $_.VideoPlaylist -or $_.DashVideo })
    $selected=@(Select-Trailers $available)
    foreach ($movie in $selected) {
        Write-Status ('[视频] '+$movie.Title)
        $sent=$false
        if ($movie.Direct) {
            try { Open-VideoLink ([string]$movie.Direct); $sent=$true }
            catch { Write-Status ('[发送失败] '+$_.Exception.GetBaseException().Message) }
        } else {
            Write-Status '[提示] Steam 只提供分段视频，未发现完整文件直链。'
        }
        while ($true) {
            if ($sent -and (Ask-Choice '浏览器是否成功接收下载任务？Y=是 N=否' @('Y','N')) -eq 'Y') { break }
            $choice=Ask-Choice '1=重新发送  2=命令行下载  3=退出此视频' @('1','2','3')
            if ($choice -eq '3') { break }
            if ($choice -eq '2') { if (-not (Save-CommandTrailer $movie $Names $Id) -and -not $script:Cancel) { $failed.Add($movie) }; break }
            if (-not $movie.Direct) { Write-Status '[提示] 此视频没有完整文件直链，请选择命令行下载或退出。'; continue }
            try { Open-VideoLink ([string]$movie.Direct); $sent=$true }
            catch { $sent=$false; Write-Status ('[发送失败] '+$_.Exception.GetBaseException().Message) }
        }
    }
    while ($failed.Count -and -not $script:Cancel) {
        Write-Status "[失败] $($failed.Count) 个视频未下载。"
        if ((Ask-Choice '是否重试失败的视频？Y=是 N=否' @('Y','N')) -ne 'Y') { break }
        Reset-Network
        $retry=@($failed); $failed.Clear()
        foreach ($movie in $retry) { if (-not (Save-CommandTrailer $movie $Names $Id) -and -not $script:Cancel) { $failed.Add($movie) } }
    }
    if ($script:VideoStageDir) {
        if (-not $script:Cancel -and -not $failed.Count) {
            $script:StageDir=$script:VideoStageDir
            Commit-StagedFiles
        } else { Write-Status "[未提交] 已下载视频保留在 $($script:VideoStageDir)" }
        if ([IO.Directory]::Exists($script:VideoStageDir) -and @(Get-ChildItem -LiteralPath $script:VideoStageDir -Force).Count -eq 0) {
            [IO.Directory]::Delete($script:VideoStageDir)
            if (@(Get-ChildItem -LiteralPath $script:VideoStageRoot -Force).Count -eq 0) { [IO.Directory]::Delete($script:VideoStageRoot) }
        }
        if ($script:CommitFailed) { Write-Status "[提交失败] 文件保留在 $($script:VideoStageDir)" }
    }
}
function Get-ImageLanguages($Entry) {
    $explicit=Get-AssetLanguage $Entry.Path
    if ($explicit) { return $explicit }
    if ($Entry.SeenLocales.Count -gt 1) { return }
    return @($Entry.Languages | Where-Object { $_ })
}

function Get-LocalImageJobs($Pictures,[uint32]$Id,$Common,$Map) {
    foreach ($picture in $Pictures) {
        $name=$picture.Name -replace ("^"+$Id+"_"),''
        $matches=@($Map.Values | Where-Object { [IO.Path]::GetFileName($_.Path) -ieq $name })
        $codes=@(Get-AssetLanguage $name)
        if (-not $codes.Count -and $matches.Count -eq 1) {
            $asset=$matches[0]
            $alternate=$Map.Values | Where-Object {
                $_.Kind -eq $asset.Kind -and ((Get-AssetLanguage $_.Path) -or $_.Languages -notcontains 'english')
            } | Select-Object -First 1
            if ($alternate -or $asset.Languages -notcontains 'english') { $codes=@(Get-ImageLanguages $asset) }
        }
        @{Picture=$picture;Path=$name;Base=(Image-Name $picture $Id $Common);Codes=$codes}
    }
}

function Select-ImageLanguages($Entries) {
    $present=@{}
    foreach ($entry in $Entries) { if ($entry.Codes.Count -eq 1) { $present[[string]$entry.Codes[0]]=$true } }
    $available=@($script:Languages.Keys | Where-Object { $present.ContainsKey($_) })
    if (-not $available.Count) { Write-Status '[图片] 当前索引只发现公开资源。'; return @{Codes=@()} }
    Write-Status '[图片语言] 默认简体中文。公开资源随所选语言一起获取。'
    if (-not $present.ContainsKey('schinese')) { Write-Status '[图片语言] 未发现独立的简体中文素材。' }
    for ($i=0; $i -lt $available.Count; $i++) { Write-Status "$($i+1). $($script:Languages[[string]$available[$i]])" }
    while ($true) {
        $line=Read-Answer '回车=默认，或用空格输入语言编号，0=返回'
        if (-not $line.Trim()) { return @{Codes=@('schinese')} }
        if ($line.Trim() -eq '0') { return }
        $indices=@(Get-Selection $line $available.Count)
        if ($indices.Count) { return @{Codes=@(foreach ($i in $indices) { $available[$i] })} }
        Write-Status '[提示] 请输入有效的语言编号。'
    }
}

function Select-Trailers($Catalog) {
    Write-Status "[宣传视频] 找到 $($Catalog.Count) 个可选版本。"
    if (-not $Catalog.Count) { return }
    Write-Status '编号 | 语言与标题 | 分辨率 | 宽高比 | 文件大小'
    for ($i=0; $i -lt $Catalog.Count; $i++) {
        $entry=$Catalog[$i]
        $label='语言未知'
        if ($entry.Language) { $label=$script:Languages[$entry.Language] }
        $dims='未知'; $size='未知'
        if ($entry.Width -gt 0 -and $entry.Height -gt 0) { $dims='{0}×{1}' -f $entry.Width,$entry.Height }
        if ($entry.Bytes -gt 0) {
            $size='{0:N1} MiB' -f ($entry.Bytes/1MB)
            if ($entry.Estimated) { $size='约 '+$size }
        }
        $ratio=Get-AspectRatio $entry.Width $entry.Height
        Write-Status ("{0}. [{1}] {2} | {3} | {4} | {5}" -f ($i+1),$label,$entry.Title,$dims,$ratio,$size)
    }
    while ($true) {
        $line=Read-Answer '回车=默认选简体中文，或用空格输入视频编号，0=返回'
        if ($line.Trim() -eq '0') { return }
        if (-not $line.Trim()) {
            $defaults=@($Catalog | Where-Object { $_.Language -in @('schinese') })
            if ($defaults.Count) { return $defaults }
            Write-Status '[提示] 未确认简体中文或英文版本。可以按编号选择。'
            continue
        }
        $indices=@(Get-Selection $line $Catalog.Count)
        if ($indices.Count) { foreach ($i in $indices) { $Catalog[$i] }; return }
        Write-Status '[提示] 请输入有效的视频编号。'
    }
}


function Save-RoutedImage($Job,[byte[]]$Bytes,[string]$Ext,[string]$Dest,$Index,[uint32]$Id,[string]$Source,$Made) {
    $label=Get-LanguageFolder $Job.Codes
    $base=$Job.Base
    foreach ($language in $script:Languages.Values) { $base=$base -replace ('_'+[regex]::Escape($language)+'(?=_高清$|$)'),'' }
    $folder=Get-SafeFolder $Dest $label
    return (Save-Image $Bytes $base $Ext $folder $Index.Hashes $Id $Source)
}

function Export-Assets($Names,[uint32]$Id,$Pictures,$Common,[string]$Mode) {
    $script:Cancel=$false; $script:PollKeys=$true; $script:TagUnsupported=$false
    $script:StageDir=$null; $script:CommitFailed=0; $stageRoot=$null
    $counts=@{IndexFailed=0;IndexSkipped=0;New=0;Same=0;Missing=0;Failed=0;Skipped=0}
    $dest=$null
    try {
        Write-Status '[进度] 获取时可按 Y 或 N 提前结束，无需回车。'
        $jobs=@()
        if ($Mode -eq 'points') { $jobs=@(Get-PointsJobs $Id) }
        else {
            $map=@{}
            if ($Mode -eq 'online') { $map=Get-IndexedAssets $Id $Common $counts }
            else { Add-LocalAssets $map $Id $Common }
            if (Check-Cancel) { return }
            $all=@(Get-LocalImageJobs $Pictures $Id $Common $map)
            if ($Mode -eq 'online') {
                foreach ($asset in $map.Values) {
                    $asset.Codes=@(Get-ImageLanguages $asset)
                    $asset.Base=Get-AssetBase $asset $Id $Common $false
                    $all+=,$asset
                }
            }
            $script:PollKeys=$false
            $selected=Select-ImageLanguages $all
            $script:PollKeys=$true
            if (-not $selected) { return }
            $jobs=@($all | Where-Object { $_.Codes.Count -ne 1 -or $_.Codes[0] -in $selected.Codes } |
                Sort-Object @{Expression={$_.Codes.Count -eq 1}},@{Expression={-not [bool]$_.Picture}},@{Expression={$_.Path}})
        }
        if (Check-Cancel) { return }
        if (-not $jobs.Count) { Write-Status '[提示] 当前选择没有可导出的素材。'; return }
        $dest=Get-Destination $Names $Id (Get-Downloads)
        if (-not $dest) { return }
        $index=Get-ExportIndex $dest $Id -PointsOnly:($Mode -eq 'points')
        $script:ConflictPolicy=''
        $script:CommitFailed=0
        $script:PendingFiles=[Collections.Generic.List[object]]::new()
        $stageRoot=Join-Path (Get-Downloads) ([IO.Path]::GetFileName($dest)+'_正在下载')
        if ([IO.Directory]::Exists($stageRoot) -and ((Get-Item -LiteralPath $stageRoot -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '临时目录是链接' }
        [void][IO.Directory]::CreateDirectory($stageRoot)
        $script:StageDir=Join-Path $stageRoot ([Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($script:StageDir)
        $made=@{}; $done=0
        Show-Progress '资源导出' 0 $jobs.Count
        $pendingJobs=@($jobs)
        do {
        $failedJobs=[Collections.Generic.List[object]]::new()
        foreach ($job in $pendingJobs) {
            if (Check-Cancel) { break }
            try {
                $saved=$null
                if ($Mode -eq 'points') { $saved=Export-PointsItem $job $dest $index }
                else {
                    $hint=[IO.Path]::GetExtension($job.Path)
                    $source=''
                    $bytes=$null
                    if ($job.Picture) { $bytes=[IO.File]::ReadAllBytes($job.Picture.FullName) }
                    else {
                        $reply=Get-AssetReply $job
                        if (Check-Cancel) { break }
                        if ($reply.Missing) { $counts.Missing++ }
                        elseif ($reply.Skipped) { throw '站点暂缓请求' }
                        elseif (-not $reply.Bytes) { throw '下载失败' }
                        $bytes=$reply.Bytes
                        if ($job.Versioned) { $source=$job.Key }
                    }
                    if ($bytes) {
                        $format=Get-MediaExtension $bytes $hint
                        if (-not $format) { throw '文件格式校验失败' }
                        $saved=Save-RoutedImage $job $bytes $format $dest $index $Id $source $made
                    } elseif ($job.Picture) { throw '本地文件为空' }
                }
                if ($saved.Status -eq 'new') { $counts.New++; Write-Status ('[新增] '+[IO.Path]::GetFileName($saved.File)) }
                elseif ($saved.Status -eq 'staged') { $counts.New++ }
                elseif ($saved.Status -eq 'same') { $counts.Same++ }
                elseif ($saved.Status -eq 'missing') { $counts.Missing++ }
            } catch {
                if (Check-Cancel) { break }
                $counts.Failed++; $failedJobs.Add($job)
                Write-Status ('[失败] '+$job.Base+$job.Title+'：'+$_.Exception.GetBaseException().Message)
            }
            $done++
            Show-Progress '资源导出' $done $jobs.Count "新增 $($counts.New) / 已有 $($counts.Same) / 失败 $($counts.Failed)" 5
        }
        $pendingJobs=@(Invoke-DownloadRetries $failedJobs)
        if ($pendingJobs.Count) { $counts.Failed-=$failedJobs.Count }
        } while ($pendingJobs.Count -gt 0)
        if (-not (Check-Cancel) -and -not $counts.Failed -and -not $counts.IndexFailed -and -not $counts.IndexSkipped) { Commit-StagedFiles }
        elseif (-not $script:Cancel -and $script:PendingFiles.Count) { Write-Status "[未提交] 还有失败的资源，已下载文件保留在 $($script:StageDir)" }
        elseif ($script:PendingFiles.Count) { Write-Status "[取消] 临时文件保留在 $($script:StageDir)" }
    } finally {
        $script:PollKeys=$false
        if ($script:Cancel) { Write-Status '[已提前结束] 已完成的文件保留。' }
        Write-Status "[结果] 已暂存或提交 $($counts.New) | 已有或相同 $($counts.Same) | 不可用 $($counts.Missing) | 失败 $($counts.Failed) | 暂缓 $($counts.Skipped)"
        if ($counts.IndexFailed -or $counts.IndexSkipped) { Write-Status "[索引] 失败 $($counts.IndexFailed) | 暂缓 $($counts.IndexSkipped)" }
        if ($script:CommitFailed) { Write-Status "[提交失败] $($script:CommitFailed) 个文件保留在临时目录 $($script:StageDir)" }
        if ($script:StageDir -and [IO.Directory]::Exists($script:StageDir) -and @(Get-ChildItem -LiteralPath $script:StageDir -Force).Count -eq 0) {
            [IO.Directory]::Delete($script:StageDir)
            if (@(Get-ChildItem -LiteralPath $stageRoot -Force).Count -eq 0) { [IO.Directory]::Delete($stageRoot) }
        }
        if ($script:TagUnsupported) { Write-Status '[增量] 当前磁盘不支持文件来源标记，仍会按内容去重。' }
    }
    if ($dest) {
        Write-Status "[导出目录] $dest"
        try { Invoke-Item -LiteralPath $dest } catch { Write-Status ('[打开失败] '+$_.Exception.GetBaseException().Message) }
        return $dest
    }
}

function Complete-SteamNames($Names,[uint32]$Id) {
    foreach ($lang in @('schinese','english')) {
        if (($lang -eq 'schinese' -and $Names.Zh) -or ($lang -eq 'english' -and $Names.En)) { continue }
        $item=Get-StoreItem $Id $lang
        if (-not $item) { $item=Get-AppDetails $Id $lang }
        if ($lang -eq 'schinese' -and (Looks-Chinese $item.name)) { Offer-Name $Names $item.name 'Steam 商店简体中文' 'zh' }
        if ($lang -eq 'english' -and (Looks-English $item.name)) { Offer-Name $Names $item.name 'Steam 商店英文' 'en' }
    }
}

Write-Status '================================================'
Write-Status '  SteamAssetCollector-MUSE v11.0 | 中文版'
Write-Status '  Copyright (C) 2026 luoyanlian | GPL-3.0-only'
Write-Status '  本软件无担保。可按 GPL v3 条款再分发，全文见 LICENSE。'
Write-Status '================================================'
Write-Status '任务结束后可以继续查询或关闭脚本。'
$script:SteamChecked=$false
$query=$null
while ($true) {
    try {
        Clear-BrowserDownloads
        $script:Cancel=$false; $script:PollKeys=$false; Reset-Network
        if (-not $script:SteamChecked) {
            $script:SteamChecked=$true
            $script:SteamRoot=Find-Steam
            if ($script:SteamRoot) { Write-Status ('[成功] Steam：'+$script:SteamRoot) }
            else { Write-Status '[提示] 未发现 Steam，可继续使用联网功能。' }
        }
        if (-not $query) {
            $inputText=(Read-Answer '请输入 Steam 链接或 AppID').Trim()
            if (-not $inputText) { continue }
            $query=Parse-Input $inputText
            if (-not $query) { Write-Status '[错误] 请输入有效的 Steam 链接或 AppID。'; continue }
        }
        $id=$query.ID; $common=@{}; $pics=@(); $cache=''
        if ($script:SteamRoot) {
            $cache=Join-Path $script:SteamRoot 'appcache\librarycache'
            $common=Get-Common $script:SteamRoot $id
            $names=Find-Names $common $script:SteamRoot $query
            $pics=@(Find-Pictures $cache $id)
        } else {
            $names=@{Zh='';En='';Original='';ZhSource='';EnSource=''}
            Offer-Name $names $query.Slug '链接名称（未经核实）'
        }
        Write-Status "AppID：$id"
        if ($names.Zh) { Write-Status ('中文名称：'+$names.Zh) }
        if ($names.En) { Write-Status ('英文名称：'+$names.En) }
        if (-not $names.Zh -and -not $names.En -and $names.Original) { Write-Status ('原始名称：'+$names.Original) }
        Write-Status "本地图片：$($pics.Count) 张"
        $action=Ask-Choice '1=打开原始资源目录  2=导出本地图片  3=联网获取图片  4=宣传视频  5=点数商店资源' @('1','2','3','4','5')
        if ($action -in @('3','4','5') -and (-not $names.Zh -or -not $names.En)) { Complete-SteamNames $names $id }
        switch ($action) {
            '1' { if ($cache) { Open-Original $cache $id $pics } else { Write-Status '[提示] 原目录不可用。' } }
            '2' { if ($pics.Count) { $null=Export-Assets $names $id $pics $common 'local' } else { Write-Status '[提示] 无本地图片。' } }
            '3' { $null=Export-Assets $names $id $pics $common 'online' }
            '4' { Send-TrailersToBrowser $names $id }
            '5' { $null=Export-Assets $names $id @() @{} 'points' }
        }
        $next=Ask-Choice '1=继续当前游戏  2=查询其他游戏  3=关闭脚本' @('1','2','3')
        if ($next -eq '3') { break }
        if ($next -eq '2') { $query=$null }
    } catch [IO.EndOfStreamException] { break }
    catch { Write-Status ('[错误] '+$_.Exception.GetBaseException().Message); $query=$null }
}
