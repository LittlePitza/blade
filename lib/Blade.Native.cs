// Blade.Native.cs — Win32 / driver interop used by blade.
// Compiled once by Blade.Core.ps1 and cached as a DLL; nothing here keeps state
// between calls except the CPU sampler. Calls that change hardware state throw on
// failure so the PowerShell layer can report it per step; the one exception is
// Display.SetRate, which returns the DISP_CHANGE_* code for the caller to judge.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace Blade.Native
{
    /// <summary>Windows power policy: power-mode overlay and per-setting AC/DC values of the active plan.</summary>
    public static class Power
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct SystemPowerStatus
        {
            // 0 battery, 1 AC, 255 unknown
            public byte ACLineStatus;
            // 128 = no battery
            public byte BatteryFlag;
            // 255 unknown
            public byte BatteryLifePercent;
            // 1 = energy saver on
            public byte SystemStatusFlag;
            // seconds, -1 unknown
            public int BatteryLifeTime;
            public int BatteryFullLifeTime;
        }

        [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr schemeGuid);
        [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid scheme);
        [DllImport("powrprof.dll")] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
        [DllImport("powrprof.dll")] static extern uint PowerReadDCValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
        [DllImport("powrprof.dll")] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
        [DllImport("powrprof.dll")] static extern uint PowerWriteDCValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
        [DllImport("powrprof.dll")] static extern uint PowerGetEffectiveOverlayScheme(out Guid overlay);
        [DllImport("powrprof.dll")] static extern uint PowerSetActiveOverlayScheme(Guid overlay);
        [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr mem);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetSystemPowerStatus(out SystemPowerStatus status);

        static void Check(uint rc, string what)
        {
            if (rc != 0) throw new Win32Exception((int)rc, what + ": " + new Win32Exception((int)rc).Message);
        }

        public static Guid GetActiveScheme()
        {
            IntPtr p;
            Check(PowerGetActiveScheme(IntPtr.Zero, out p), "PowerGetActiveScheme");
            try { return (Guid)Marshal.PtrToStructure(p, typeof(Guid)); }
            finally { LocalFree(p); }
        }

        public static uint ReadValue(Guid subgroup, Guid setting, bool onBattery)
        {
            Guid scheme = GetActiveScheme();
            uint value;
            uint rc = onBattery
                ? PowerReadDCValueIndex(IntPtr.Zero, ref scheme, ref subgroup, ref setting, out value)
                : PowerReadACValueIndex(IntPtr.Zero, ref scheme, ref subgroup, ref setting, out value);
            Check(rc, "PowerRead" + (onBattery ? "DC" : "AC") + "ValueIndex");
            return value;
        }

        /// <summary>Writes one value into the active plan and re-activates the plan so it takes effect.</summary>
        public static void WriteValue(Guid subgroup, Guid setting, bool onBattery, uint value)
        {
            Guid scheme = GetActiveScheme();
            uint rc = onBattery
                ? PowerWriteDCValueIndex(IntPtr.Zero, ref scheme, ref subgroup, ref setting, value)
                : PowerWriteACValueIndex(IntPtr.Zero, ref scheme, ref subgroup, ref setting, value);
            Check(rc, "PowerWrite" + (onBattery ? "DC" : "AC") + "ValueIndex");
            Check(PowerSetActiveScheme(IntPtr.Zero, ref scheme), "PowerSetActiveScheme");
        }

        /// <summary>The power-mode overlay in effect (Guid.Empty = balanced).</summary>
        public static Guid GetOverlay()
        {
            Guid overlay;
            Check(PowerGetEffectiveOverlayScheme(out overlay), "PowerGetEffectiveOverlayScheme");
            return overlay;
        }

        public static void SetOverlay(Guid overlay)
        {
            Check(PowerSetActiveOverlayScheme(overlay), "PowerSetActiveOverlayScheme");
        }

        public static SystemPowerStatus GetStatus()
        {
            SystemPowerStatus status;
            if (!GetSystemPowerStatus(out status)) throw new Win32Exception(Marshal.GetLastWin32Error());
            return status;
        }
    }

    /// <summary>Primary display mode (refresh rate) via the classic display-settings API.</summary>
    public static class Display
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct DEVMODE
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
            public ushort dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
            public uint dmFields;
            public int dmPositionX, dmPositionY;
            public uint dmDisplayOrientation, dmDisplayFixedOutput;
            public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
            public ushort dmLogPixels;
            public uint dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
            public uint dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
        }

        const int ENUM_CURRENT_SETTINGS = -1;
        const uint DM_BITSPERPEL = 0x40000, DM_PELSWIDTH = 0x80000, DM_PELSHEIGHT = 0x100000, DM_DISPLAYFREQUENCY = 0x400000;
        const uint CDS_UPDATEREGISTRY = 0x1, CDS_TEST = 0x2;

        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string device, int mode, ref DEVMODE dm);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsExW(string device, ref DEVMODE dm, IntPtr hwnd, uint flags, IntPtr lparam);

        static DEVMODE NewMode()
        {
            var dm = new DEVMODE();
            dm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODE));
            return dm;
        }

        static bool TryCurrent(out DEVMODE dm)
        {
            dm = NewMode();
            return EnumDisplaySettingsW(null, ENUM_CURRENT_SETTINGS, ref dm);
        }

        /// <summary>{ width, height, refreshHz } of the primary display, or null when there is no desktop.</summary>
        public static int[] GetCurrent()
        {
            DEVMODE dm;
            if (!TryCurrent(out dm)) return null;
            return new[] { (int)dm.dmPelsWidth, (int)dm.dmPelsHeight, (int)dm.dmDisplayFrequency };
        }

        /// <summary>Refresh rates the primary display offers at its current resolution and colour depth, ascending.</summary>
        public static int[] GetRates()
        {
            DEVMODE cur;
            if (!TryCurrent(out cur)) return new int[0];
            var rates = new SortedSet<int>();
            var dm = NewMode();
            for (int i = 0; EnumDisplaySettingsW(null, i, ref dm); i++)
            {
                if (dm.dmPelsWidth == cur.dmPelsWidth && dm.dmPelsHeight == cur.dmPelsHeight && dm.dmBitsPerPel == cur.dmBitsPerPel)
                    rates.Add((int)dm.dmDisplayFrequency);
            }
            var result = new int[rates.Count];
            rates.CopyTo(result);
            return result;
        }

        /// <summary>Changes only the refresh rate. Returns the DISP_CHANGE_* code (0 = success).
        /// The mode is validated with CDS_TEST first, so an unsupported rate never blanks the screen.</summary>
        public static int SetRate(int hz, bool testOnly)
        {
            DEVMODE dm;
            if (!TryCurrent(out dm)) return -1;
            dm.dmDisplayFrequency = (uint)hz;
            dm.dmFields = DM_BITSPERPEL | DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY;
            int rc = ChangeDisplaySettingsExW(null, ref dm, IntPtr.Zero, CDS_TEST, IntPtr.Zero);
            if (rc != 0 || testOnly) return rc;
            return ChangeDisplaySettingsExW(null, ref dm, IntPtr.Zero, CDS_UPDATEREGISTRY, IntPtr.Zero);
        }
    }

    /// <summary>NVIDIA driver settings (DRS) of the global/base profile through nvapi64.dll.</summary>
    public static class Nvidia
    {
        // Setting id of "Power management mode".
        public const uint PreferredPState = 0x1057EB71;
        public const int SettingNotFound = -160;
        // NVAPI_INVALID_USER_PRIVILEGE: saving to the driver database needs administrator rights.
        public const int InsufficientPrivilege = -137;

        const uint IdInitialize = 0x0150E828, IdCreateSession = 0x0694D52E, IdDestroySession = 0xDAD9CFF8,
                   IdLoadSettings = 0x375DBD6B, IdSaveSettings = 0xFCBC7E14, IdGetBaseProfile = 0xDA8466A0,
                   IdGetSetting = 0x73BF8338, IdSetSetting = 0x577DD202, IdEnumValues = 0x2EC39F90;

        // NVDRS_SETTING (v1) layout: version, name[2048 wchar], id, type, location, isCurrentPredefined,
        // isPredefinedValid, predefined value union (4100 bytes), current value union (4100 bytes).
        const int SettingSize = 12320, OffId = 4100, OffType = 4104, OffCurrent = 8220;
        // NVDRS_SETTING_VALUES (v1): version, count, type, default union (4100), values[100] unions.
        const int ValuesSize = 414112, OffDefault = 12;

        [DllImport("nvapi64.dll", EntryPoint = "nvapi_QueryInterface", CallingConvention = CallingConvention.Cdecl)]
        static extern IntPtr QueryInterface(uint id);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnVoid();
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnOutHandle(out IntPtr handle);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnHandle(IntPtr handle);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnProfile(IntPtr session, out IntPtr profile);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnGet(IntPtr session, IntPtr profile, uint id, IntPtr setting);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnSet(IntPtr session, IntPtr profile, IntPtr setting);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnEnum(uint id, ref uint max, IntPtr values);

        static T Fn<T>(uint id) where T : class
        {
            IntPtr p = QueryInterface(id);
            if (p == IntPtr.Zero) throw new InvalidOperationException("NVAPI no expone la función 0x" + id.ToString("X8"));
            return (T)(object)Marshal.GetDelegateForFunctionPointer(p, typeof(T));
        }

        static void Check(int rc, string what)
        {
            if (rc == InsufficientPrivilege)
                throw new InvalidOperationException("Cambiar el ajuste de NVIDIA requiere permisos de administrador: ejecuta blade desde una consola de administrador.");
            if (rc != 0) throw new InvalidOperationException("NVAPI " + what + " devolvió " + rc);
        }

        static IntPtr AllocZeroed(int size)
        {
            IntPtr mem = Marshal.AllocHGlobal(size);
            for (int i = 0; i < size; i += 4) Marshal.WriteInt32(mem, i, 0);
            return mem;
        }

        /// <summary>True when the NVIDIA driver library is present and initialises.</summary>
        public static bool IsAvailable()
        {
            try { return Fn<FnVoid>(IdInitialize)() == 0; }
            catch (DllNotFoundException) { return false; }
            catch (BadImageFormatException) { return false; }
            catch (InvalidOperationException) { return false; }
        }

        delegate T SessionWork<T>(IntPtr session, IntPtr profile);

        static T WithBaseProfile<T>(SessionWork<T> work)
        {
            Check(Fn<FnVoid>(IdInitialize)(), "Initialize");
            IntPtr session;
            Check(Fn<FnOutHandle>(IdCreateSession)(out session), "DRS_CreateSession");
            try
            {
                Check(Fn<FnHandle>(IdLoadSettings)(session), "DRS_LoadSettings");
                IntPtr profile;
                Check(Fn<FnProfile>(IdGetBaseProfile)(session, out profile), "DRS_GetBaseProfile");
                return work(session, profile);
            }
            finally { Fn<FnHandle>(IdDestroySession)(session); }
        }

        /// <summary>Reads a DWORD setting from the global profile; null when the profile does not override it.</summary>
        public static uint? GetGlobalDword(uint settingId)
        {
            return WithBaseProfile<uint?>((session, profile) =>
            {
                IntPtr mem = AllocZeroed(SettingSize);
                try
                {
                    Marshal.WriteInt32(mem, 0, SettingSize | (1 << 16));
                    int rc = Fn<FnGet>(IdGetSetting)(session, profile, settingId, mem);
                    if (rc == SettingNotFound) return null;
                    Check(rc, "DRS_GetSetting");
                    return (uint)Marshal.ReadInt32(mem, OffCurrent);
                }
                finally { Marshal.FreeHGlobal(mem); }
            });
        }

        /// <summary>Writes a DWORD setting into the global profile and saves the driver database.</summary>
        public static void SetGlobalDword(uint settingId, uint value)
        {
            WithBaseProfile<bool>((session, profile) =>
            {
                IntPtr mem = AllocZeroed(SettingSize);
                try
                {
                    Marshal.WriteInt32(mem, 0, SettingSize | (1 << 16));
                    Marshal.WriteInt32(mem, OffId, (int)settingId);
                    // 0 = NVDRS_DWORD_TYPE
                    Marshal.WriteInt32(mem, OffType, 0);
                    Marshal.WriteInt32(mem, OffCurrent, (int)value);
                    Check(Fn<FnSet>(IdSetSetting)(session, profile, mem), "DRS_SetSetting");
                    Check(Fn<FnHandle>(IdSaveSettings)(session), "DRS_SaveSettings");
                    return true;
                }
                finally { Marshal.FreeHGlobal(mem); }
            });
        }

        /// <summary>The driver's own default for a DWORD setting.</summary>
        public static uint GetDefaultDword(uint settingId)
        {
            Check(Fn<FnVoid>(IdInitialize)(), "Initialize");
            IntPtr mem = AllocZeroed(ValuesSize);
            try
            {
                Marshal.WriteInt32(mem, 0, ValuesSize | (1 << 16));
                uint max = 100;
                Check(Fn<FnEnum>(IdEnumValues)(settingId, ref max, mem), "DRS_EnumAvailableSettingValues");
                return (uint)Marshal.ReadInt32(mem, OffDefault);
            }
            finally { Marshal.FreeHGlobal(mem); }
        }
    }

    /// <summary>Raw HID feature-report transport (used for the Razer embedded controller).</summary>
    public static class Hid
    {
        public sealed class DeviceInfo
        {
            public string Path;
            public ushort VendorId, ProductId, UsagePage, Usage, FeatureLength;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct SP_DEVICE_INTERFACE_DATA { public int cbSize; public Guid classGuid; public int flags; public IntPtr reserved; }

        [StructLayout(LayoutKind.Sequential)]
        struct HIDD_ATTRIBUTES { public int Size; public ushort VendorID, ProductID, VersionNumber; }

        [StructLayout(LayoutKind.Sequential)]
        struct HIDP_CAPS
        {
            public ushort Usage, UsagePage, InputReportByteLength, OutputReportByteLength, FeatureReportByteLength;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)] public ushort[] Reserved;
            public ushort c0, c1, c2, c3, c4, c5, c6, c7, c8, c9;
        }

        const int DIGCF_PRESENT = 0x2, DIGCF_DEVICEINTERFACE = 0x10;
        const uint FILE_SHARE_RW = 0x3, OPEN_EXISTING = 3;

        [DllImport("hid.dll")] static extern void HidD_GetHidGuid(out Guid guid);
        [DllImport("hid.dll")] static extern bool HidD_GetAttributes(SafeFileHandle h, ref HIDD_ATTRIBUTES attributes);
        [DllImport("hid.dll")] static extern bool HidD_GetPreparsedData(SafeFileHandle h, out IntPtr data);
        [DllImport("hid.dll")] static extern bool HidD_FreePreparsedData(IntPtr data);
        [DllImport("hid.dll")] static extern int HidP_GetCaps(IntPtr data, ref HIDP_CAPS caps);
        [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_SetFeature(SafeFileHandle h, byte[] buffer, int length);
        [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_GetFeature(SafeFileHandle h, byte[] buffer, int length);
        [DllImport("setupapi.dll", SetLastError = true)] static extern IntPtr SetupDiGetClassDevs(ref Guid guid, IntPtr enumerator, IntPtr hwnd, int flags);
        [DllImport("setupapi.dll", SetLastError = true)] static extern bool SetupDiEnumDeviceInterfaces(IntPtr set, IntPtr devInfo, ref Guid guid, int index, ref SP_DEVICE_INTERFACE_DATA data);
        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr set, ref SP_DEVICE_INTERFACE_DATA data, IntPtr detail, int size, out int required, IntPtr devInfo);
        [DllImport("setupapi.dll")] static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        // Keyboards and mice are owned by Windows, so they only open with zero access rights;
        // feature reports still go through such a handle.
        static SafeFileHandle Open(string path)
        {
            return CreateFile(path, 0, FILE_SHARE_RW, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
        }

        /// <summary>All present HID interfaces of a vendor, with their top-level usage and feature-report size.</summary>
        public static List<DeviceInfo> Enumerate(ushort vendorId)
        {
            var result = new List<DeviceInfo>();
            Guid hidGuid;
            HidD_GetHidGuid(out hidGuid);
            IntPtr set = SetupDiGetClassDevs(ref hidGuid, IntPtr.Zero, IntPtr.Zero, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
            if (set == new IntPtr(-1)) return result;
            try
            {
                string needle = "vid_" + vendorId.ToString("x4");
                for (int i = 0; ; i++)
                {
                    var data = new SP_DEVICE_INTERFACE_DATA();
                    data.cbSize = Marshal.SizeOf(typeof(SP_DEVICE_INTERFACE_DATA));
                    if (!SetupDiEnumDeviceInterfaces(set, IntPtr.Zero, ref hidGuid, i, ref data)) break;
                    int required;
                    SetupDiGetDeviceInterfaceDetail(set, ref data, IntPtr.Zero, 0, out required, IntPtr.Zero);
                    if (required <= 0) continue;
                    IntPtr detail = Marshal.AllocHGlobal(required);
                    try
                    {
                        // cbSize of SP_DEVICE_INTERFACE_DETAIL_DATA_W
                        Marshal.WriteInt32(detail, IntPtr.Size == 8 ? 8 : 6);
                        if (!SetupDiGetDeviceInterfaceDetail(set, ref data, detail, required, out required, IntPtr.Zero)) continue;
                        string path = Marshal.PtrToStringUni(detail + 4);
                        if (path == null || path.IndexOf(needle, StringComparison.OrdinalIgnoreCase) < 0) continue;
                        using (SafeFileHandle h = Open(path))
                        {
                            if (h.IsInvalid) continue;
                            var attributes = new HIDD_ATTRIBUTES();
                            attributes.Size = Marshal.SizeOf(typeof(HIDD_ATTRIBUTES));
                            if (!HidD_GetAttributes(h, ref attributes) || attributes.VendorID != vendorId) continue;
                            var caps = new HIDP_CAPS();
                            IntPtr preparsed;
                            if (HidD_GetPreparsedData(h, out preparsed))
                            {
                                try { HidP_GetCaps(preparsed, ref caps); }
                                finally { HidD_FreePreparsedData(preparsed); }
                            }
                            result.Add(new DeviceInfo
                            {
                                Path = path,
                                VendorId = attributes.VendorID,
                                ProductId = attributes.ProductID,
                                UsagePage = caps.UsagePage,
                                Usage = caps.Usage,
                                FeatureLength = caps.FeatureReportByteLength
                            });
                        }
                    }
                    finally { Marshal.FreeHGlobal(detail); }
                }
            }
            finally { SetupDiDestroyDeviceInfoList(set); }
            return result;
        }

        /// <summary>Sends one feature report (report id 0) and reads the reply after <paramref name="delayMs"/>.
        /// A named mutex serialises concurrent blade processes on the same device.</summary>
        public static byte[] FeatureExchange(string path, byte[] payload, int featureLength, int delayMs)
        {
            if (payload == null || payload.Length != featureLength - 1)
                throw new ArgumentException("El informe debe medir " + (featureLength - 1) + " bytes.");
            using (var gate = new Mutex(false, @"Local\BladeEmbeddedController"))
            {
                bool owned = false;
                try
                {
                    try { owned = gate.WaitOne(3000); }
                    catch (AbandonedMutexException) { owned = true; }
                    if (!owned) throw new TimeoutException("El controlador integrado está ocupado por otro proceso de blade.");
                    using (SafeFileHandle h = Open(path))
                    {
                        if (h.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error(), "No se pudo abrir el dispositivo HID");
                        var send = new byte[featureLength];
                        Buffer.BlockCopy(payload, 0, send, 1, payload.Length);
                        if (!HidD_SetFeature(h, send, send.Length))
                            throw new Win32Exception(Marshal.GetLastWin32Error(), "HidD_SetFeature");
                        // Thread.Sleep rounds up to the ~15 ms system tick; spin for short, exact waits.
                        var wait = System.Diagnostics.Stopwatch.StartNew();
                        if (delayMs > 20) Thread.Sleep(delayMs);
                        else while (wait.ElapsedMilliseconds < delayMs) Thread.SpinWait(200);
                        var receive = new byte[featureLength];
                        if (!HidD_GetFeature(h, receive, receive.Length))
                            throw new Win32Exception(Marshal.GetLastWin32Error(), "HidD_GetFeature");
                        var reply = new byte[featureLength - 1];
                        Buffer.BlockCopy(receive, 1, reply, 0, reply.Length);
                        return reply;
                    }
                }
                finally { if (owned) gate.ReleaseMutex(); }
            }
        }
    }

    /// <summary>Cheap CPU telemetry that does not depend on localized performance-counter names.</summary>
    public static class Cpu
    {
        [StructLayout(LayoutKind.Sequential)]
        struct PROCESSOR_POWER_INFORMATION { public uint Number, MaxMhz, CurrentMhz, MhzLimit, MaxIdleState, CurrentIdleState; }

        [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
        [DllImport("powrprof.dll")] static extern uint CallNtPowerInformation(int level, IntPtr input, int inputSize, IntPtr output, int outputSize);

        static long lastIdle, lastKernel, lastUser;
        static readonly object sync = new object();

        /// <summary>Total CPU load (0–100) since the previous call; the first call primes the sampler.</summary>
        public static double SampleLoad()
        {
            long idle, kernel, user;
            if (!GetSystemTimes(out idle, out kernel, out user)) return 0;
            lock (sync)
            {
                long dIdle = idle - lastIdle, dTotal = (kernel - lastKernel) + (user - lastUser);
                bool primed = lastKernel != 0 || lastUser != 0;
                lastIdle = idle; lastKernel = kernel; lastUser = user;
                if (!primed || dTotal <= 0) return 0;
                return Math.Max(0.0, Math.Min(100.0, 100.0 * (dTotal - dIdle) / dTotal));
            }
        }

        /// <summary>{ averageCurrentMhz, maxMhz } across logical processors, or null if unavailable.</summary>
        public static int[] GetFrequency()
        {
            int count = Environment.ProcessorCount;
            int size = Marshal.SizeOf(typeof(PROCESSOR_POWER_INFORMATION));
            IntPtr mem = Marshal.AllocHGlobal(size * count);
            try
            {
                // Information level 11 = ProcessorInformation.
                if (CallNtPowerInformation(11, IntPtr.Zero, 0, mem, size * count) != 0) return null;
                long sum = 0; uint max = 0;
                for (int i = 0; i < count; i++)
                {
                    var info = (PROCESSOR_POWER_INFORMATION)Marshal.PtrToStructure(mem + i * size, typeof(PROCESSOR_POWER_INFORMATION));
                    sum += info.CurrentMhz;
                    if (info.MaxMhz > max) max = info.MaxMhz;
                }
                return new[] { (int)(sum / count), (int)max };
            }
            finally { Marshal.FreeHGlobal(mem); }
        }
    }

    /// <summary>One adapter as ADL reports it (only the fields blade reads).</summary>
    public sealed class AdlAdapter
    {
        public int Index;
        public int VendorId;
        public string Name;
        public bool Present;
        public bool Active;
    }

    /// <summary>Vari-Bright (adaptive panel backlight) state of one adapter.</summary>
    public sealed class AdlVariBright
    {
        public bool Supported;
        public bool Enabled;
        public int Version;
    }

    /// <summary>
    /// AMD Display Library (atiadlxx.dll, flat C exports). Only the exports blade needs: adapter list
    /// and the Vari-Bright query/switch. Each call opens a short-lived ADL context and destroys it.
    /// A missing library or export surfaces as DllNotFoundException / EntryPointNotFoundException.
    /// </summary>
    public static class Adl
    {
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        public delegate IntPtr AdlMalloc(int size);

        // Kept in a static field: ADL calls back into it for as long as the context lives.
        static readonly AdlMalloc Allocator = delegate(int size) { return Marshal.AllocCoTaskMem(size); };

        [DllImport("atiadlxx.dll")] static extern int ADL2_Main_Control_Create(AdlMalloc callback, int enumConnectedAdapters, out IntPtr context);
        [DllImport("atiadlxx.dll")] static extern int ADL2_Main_Control_Destroy(IntPtr context);
        [DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_NumberOfAdapters_Get(IntPtr context, out int count);
        [DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_AdapterInfo_Get(IntPtr context, IntPtr info, int inputSize);
        [DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_Active_Get(IntPtr context, int adapterIndex, out int status);
        [DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_VariBright_Caps(IntPtr context, int adapterIndex, out int supported, out int enabled, out int version);
        [DllImport("atiadlxx.dll")] static extern int ADL2_Adapter_VariBrightEnable_Set(IntPtr context, int adapterIndex, int enabled);

        // AdapterInfo is 1572 bytes on Windows; the offsets below are the ones blade reads.
        public const int AdapterInfoSize = 1572;
        const int OffsetIndex = 4, OffsetVendorId = 276, OffsetName = 280, NameLength = 256, OffsetPresent = 792;

        static void Check(int rc, string what)
        {
            // ADL_OK is 0 and the positive codes are warnings; every negative code is an error.
            if (rc < 0) throw new Win32Exception(rc, what + " failed with ADL code " + rc + (rc == -8 ? " (not supported)" : ""));
        }

        static T WithContext<T>(Func<IntPtr, T> action)
        {
            IntPtr context;
            Check(ADL2_Main_Control_Create(Allocator, 1, out context), "ADL2_Main_Control_Create");
            try { return action(context); }
            finally { ADL2_Main_Control_Destroy(context); }
        }

        /// <summary>Reads the adapters out of a raw array of AdapterInfo records (no struct marshalling).</summary>
        public static AdlAdapter[] ParseAdapterInfo(byte[] buffer, int count)
        {
            var adapters = new List<AdlAdapter>();
            for (int i = 0; i < count && (i + 1) * AdapterInfoSize <= buffer.Length; i++)
            {
                int start = i * AdapterInfoSize;
                var adapter = new AdlAdapter();
                adapter.Index = BitConverter.ToInt32(buffer, start + OffsetIndex);
                adapter.VendorId = BitConverter.ToInt32(buffer, start + OffsetVendorId);
                adapter.Present = BitConverter.ToInt32(buffer, start + OffsetPresent) != 0;
                int length = 0;
                while (length < NameLength && buffer[start + OffsetName + length] != 0) length++;
                adapter.Name = System.Text.Encoding.ASCII.GetString(buffer, start + OffsetName, length);
                adapters.Add(adapter);
            }
            return adapters.ToArray();
        }

        /// <summary>All adapters ADL knows, each marked Active when ADL says it is.</summary>
        public static AdlAdapter[] GetAdapters()
        {
            return WithContext<AdlAdapter[]>(delegate(IntPtr context)
            {
                int count;
                Check(ADL2_Adapter_NumberOfAdapters_Get(context, out count), "ADL2_Adapter_NumberOfAdapters_Get");
                if (count <= 0) return new AdlAdapter[0];
                int size = count * AdapterInfoSize;
                IntPtr memory = Marshal.AllocHGlobal(size);
                try
                {
                    for (int i = 0; i < size; i++) Marshal.WriteByte(memory, i, 0);
                    Check(ADL2_Adapter_AdapterInfo_Get(context, memory, size), "ADL2_Adapter_AdapterInfo_Get");
                    var raw = new byte[size];
                    Marshal.Copy(memory, raw, 0, size);
                    AdlAdapter[] adapters = ParseAdapterInfo(raw, count);
                    foreach (AdlAdapter adapter in adapters)
                    {
                        int status;
                        if (ADL2_Adapter_Active_Get(context, adapter.Index, out status) >= 0) adapter.Active = status != 0;
                    }
                    return adapters;
                }
                finally { Marshal.FreeHGlobal(memory); }
            });
        }

        public static AdlVariBright GetVariBright(int adapterIndex)
        {
            return WithContext<AdlVariBright>(delegate(IntPtr context)
            {
                int supported, enabled, version;
                Check(ADL2_Adapter_VariBright_Caps(context, adapterIndex, out supported, out enabled, out version), "ADL2_Adapter_VariBright_Caps");
                var caps = new AdlVariBright();
                caps.Supported = supported != 0;
                caps.Enabled = enabled != 0;
                caps.Version = version;
                return caps;
            });
        }

        public static void SetVariBright(int adapterIndex, bool enabled)
        {
            WithContext<int>(delegate(IntPtr context)
            {
                Check(ADL2_Adapter_VariBrightEnable_Set(context, adapterIndex, enabled ? 1 : 0), "ADL2_Adapter_VariBrightEnable_Set");
                return 0;
            });
        }
    }
}
