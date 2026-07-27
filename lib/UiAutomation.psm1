Set-StrictMode -Version 2.0

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

if (-not ('AdCadenceNativeUi' -as [type])) {
    Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public sealed class AdCadenceWindowInfo {
    public IntPtr Handle;
    public uint ProcessId;
    public string Title;
    public string ClassName;
}

public static class AdCadenceNativeUi {
    public delegate bool EnumWindowsProc(IntPtr handle, IntPtr parameter);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback, IntPtr parameter);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr handle);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr handle, out uint processId);
    [DllImport("user32.dll")] static extern int GetWindowText(IntPtr handle, StringBuilder text, int count);
    [DllImport("user32.dll")] static extern int GetClassName(IntPtr handle, StringBuilder text, int count);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint source, uint target, bool attach);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr handle, int command);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr handle);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr handle);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr handle, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr handle, out Rect rect);

    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int Left; public int Top; public int Right; public int Bottom; }

    public static AdCadenceWindowInfo[] GetWindows(uint[] processIds) {
        HashSet<uint> wanted = new HashSet<uint>(processIds);
        List<AdCadenceWindowInfo> result = new List<AdCadenceWindowInfo>();
        EnumWindows(delegate(IntPtr handle, IntPtr parameter) {
            uint processId;
            GetWindowThreadProcessId(handle, out processId);
            if (wanted.Contains(processId) && IsWindowVisible(handle)) {
                StringBuilder title = new StringBuilder(1024);
                StringBuilder className = new StringBuilder(256);
                GetWindowText(handle, title, title.Capacity);
                GetClassName(handle, className, className.Capacity);
                result.Add(new AdCadenceWindowInfo { Handle=handle, ProcessId=processId, Title=title.ToString(), ClassName=className.ToString() });
            }
            return true;
        }, IntPtr.Zero);
        return result.ToArray();
    }

    public static bool Focus(IntPtr handle) {
        uint ignored;
        IntPtr foreground = GetForegroundWindow();
        uint foregroundThread = GetWindowThreadProcessId(foreground, out ignored);
        uint targetThread = GetWindowThreadProcessId(handle, out ignored);
        uint currentThread = GetCurrentThreadId();
        AttachThreadInput(currentThread, foregroundThread, true);
        AttachThreadInput(currentThread, targetThread, true);
        ShowWindow(handle, 1);
        BringWindowToTop(handle);
        bool result = SetForegroundWindow(handle);
        AttachThreadInput(currentThread, targetThread, false);
        AttachThreadInput(currentThread, foregroundThread, false);
        return result;
    }

    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        mouse_event(2, 0, 0, 0, UIntPtr.Zero);
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }

    public static bool ClickControl(IntPtr handle) {
        if (handle == IntPtr.Zero) return false;
        Rect rect;
        if (!GetClientRect(handle, out rect)) return false;
        int x = Math.Max(1, (rect.Right - rect.Left) / 2);
        int y = Math.Max(1, (rect.Bottom - rect.Top) / 2);
        IntPtr point = new IntPtr((y << 16) | (x & 0xFFFF));
        SendMessage(handle, 0x0201, new IntPtr(1), point);
        SendMessage(handle, 0x0202, IntPtr.Zero, point);
        return true;
    }
}
'@
}

function Get-AutomationProcessIds {
    param([int[]]$ProcessIds,[string[]]$ProcessNames)
    $ids = @($ProcessIds)
    foreach ($name in @($ProcessNames | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        $ids += @(Get-Process -Name $name -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    }
    return @($ids | Select-Object -Unique)
}

function Get-AutomationTopWindows {
    param([int[]]$ProcessIds,[string[]]$ProcessNames)
    $ids = @(Get-AutomationProcessIds -ProcessIds $ProcessIds -ProcessNames $ProcessNames)
    if ($ids.Count -eq 0) { return @() }
    $uintIds = [uint32[]]$ids
    return @([AdCadenceNativeUi]::GetWindows($uintIds))
}

function Wait-AutomationWindow {
    param(
        [int[]]$ProcessIds,
        [string[]]$ProcessNames,
        [string[]]$Titles,
        [string[]]$ClassNames,
        [string]$ExecutablePath,
        [long[]]$ExcludeHandles = @(),
        [int]$TimeoutSeconds = 30
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        foreach ($window in @(Get-AutomationTopWindows -ProcessIds $ProcessIds -ProcessNames $ProcessNames)) {
            if ($ExcludeHandles -contains $window.Handle.ToInt64()) { continue }
            if ($ExecutablePath) {
                try { $candidatePath = (Get-Process -Id $window.ProcessId -ErrorAction Stop).MainModule.FileName }
                catch { continue }
                if (-not ([IO.Path]::GetFullPath($candidatePath)).Equals([IO.Path]::GetFullPath($ExecutablePath), [StringComparison]::OrdinalIgnoreCase)) { continue }
            }
            $titleMatch = (-not $Titles -or @($Titles | Where-Object { $window.Title -like "*$_*" }).Count -gt 0)
            $classMatch = (-not $ClassNames -or $ClassNames -contains $window.ClassName)
            if ($titleMatch -and $classMatch) {
                try { $element = [Windows.Automation.AutomationElement]::FromHandle($window.Handle) }
                catch { $element = $null }
                if ($element) {
                    return [pscustomobject]@{ Handle=$window.Handle; ProcessId=[int]$window.ProcessId; Title=$window.Title; ClassName=$window.ClassName; Element=$element }
                }
            }
        }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    $identity = (@($Titles) + @($ClassNames) | Where-Object { $_ }) -join ', '
    throw "Timed out waiting for automation window: $identity"
}

function Find-AutomationElement {
    param(
        [Parameter(Mandatory=$true)]$Root,
        [Parameter(Mandatory=$true)][string[]]$Names,
        [int]$TimeoutSeconds = 10,
        [switch]$RequireEnabled
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        foreach ($name in $Names) {
            try {
                $condition = New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty, $name)
                $element = $Root.FindFirst([Windows.Automation.TreeScope]::Descendants, $condition)
                if ($element -and (-not $RequireEnabled -or $element.Current.IsEnabled)) { return $element }
            }
            catch { }
        }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $deadline)
    throw "Automation element not found: $($Names -join ', ')"
}

function Set-AutomationForeground {
    param([Parameter(Mandatory=$true)][IntPtr]$Handle)
    if (-not [AdCadenceNativeUi]::Focus($Handle)) { throw "Unable to focus window handle $Handle" }
}

function Invoke-AutomationClick {
    param([Parameter(Mandatory=$true)]$Element,[Parameter(Mandatory=$true)][IntPtr]$OwnerHandle)
    $nativeHandle = [IntPtr]$Element.Current.NativeWindowHandle
    if ($nativeHandle -ne [IntPtr]::Zero -and [AdCadenceNativeUi]::ClickControl($nativeHandle)) { return }
    Set-AutomationForeground -Handle $OwnerHandle
    $point = $Element.GetClickablePoint()
    [AdCadenceNativeUi]::Click([int]$point.X, [int]$point.Y)
}

function Get-CurrentAutomationSheet {
    param([Parameter(Mandatory=$true)]$Root)
    try {
        $all = $Root.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition)
        foreach ($element in $all) {
            if ($element.Current.Name -like 'Sheet_*') { return $element.Current.Name }
        }
    }
    catch { }
    return $null
}

function Wait-OutputFileStable {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [int]$TimeoutSeconds = 60,
        [int]$PollMilliseconds = 250,
        [int]$StablePolls = 3
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $lastLength = -1L
    $stable = 0
    do {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            $item = Get-Item -LiteralPath $Path
            if ($item.Length -gt 0 -and $item.Length -eq $lastLength) { $stable++ } else { $stable = 0 }
            $lastLength = $item.Length
            if ($stable -ge $StablePolls) { return $item }
        }
        Start-Sleep -Milliseconds $PollMilliseconds
    } while ((Get-Date) -lt $deadline)
    throw "Output file did not become stable: $Path"
}

function Start-ManagedProcess {
    param([string]$FilePath,[string[]]$Arguments)
    $argumentText = @($Arguments | ForEach-Object { '"' + ($_ -replace '"','\"') + '"' })
    return Start-Process -FilePath $FilePath -ArgumentList $argumentText -PassThru
}

Export-ModuleMember -Function Get-AutomationTopWindows,Wait-AutomationWindow,Find-AutomationElement,Set-AutomationForeground,Invoke-AutomationClick,Get-CurrentAutomationSheet,Wait-OutputFileStable,Start-ManagedProcess
