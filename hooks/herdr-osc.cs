// Herdr OSC 7501 writer for Mistral Vibe hooks (Windows).
// Usage: herdr-osc.exe "state=working:app=vibe" [pid1 pid2 ...]
// Attaches to the console of the first attachable pid (the Vibe process,
// whose console is the herdr-core ConPTY pane), then writes the OSC 7501
// report to CONOUT$. Fails silently: telemetry must never break a turn.
using System;
using System.Runtime.InteropServices;
using System.Text;

class HerdrOsc
{
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool AttachConsole(uint pid);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFile(string name, uint access, uint share,
        IntPtr sa, uint mode, uint flags, IntPtr tmpl);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteFile(IntPtr h, byte[] buf, uint len,
        out uint written, IntPtr ov);

    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr h);

    static int Main(string[] args)
    {
        if (args.Length < 1 || args[0].Length == 0) return 0;

        for (int i = 1; i < args.Length; i++)
        {
            uint pid;
            if (uint.TryParse(args[i], out pid) && AttachConsole(pid))
                break;
        }

        const uint GENERIC_WRITE = 0x40000000;
        const uint OPEN_EXISTING = 3;
        IntPtr h = CreateFile("CONOUT$", GENERIC_WRITE, 7, IntPtr.Zero,
            OPEN_EXISTING, 0, IntPtr.Zero);
        if (h == IntPtr.Zero || h == new IntPtr(-1)) return 0;

        string s = "\x1b]7501;" + args[0] + "\a";
        byte[] buf = Encoding.ASCII.GetBytes(s);
        uint written;
        WriteFile(h, buf, (uint)buf.Length, out written, IntPtr.Zero);
        CloseHandle(h);
        return 0;
    }
}
