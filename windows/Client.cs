// Golden Remote client core (no UI): one RDP session per employee, each published program window is a local window.
// Password comes from the GR_PASS environment variable, commands from stdin: launch <alias> | cut | quit
using System; using System.IO; using System.Threading; using System.Windows.Forms; using AxMSTSCLib; using MSTSCLib;
class Client : Form {
  readonly AxMsRdpClient9NotSafeForScripting ax = new AxMsRdpClient9NotSafeForScripting();
  readonly string host, user, log; readonly int port; readonly System.Collections.Generic.Queue<string> want = new System.Collections.Generic.Queue<string>();
  bool logged, quit; DateTime lost;
  void Log(string s) { File.AppendAllText(log, DateTime.Now.ToString("HH:mm:ss.fff ") + s + Environment.NewLine); }
  Client(string[] a) { host = a[0]; port = int.Parse(a[1]); user = a[2]; log = a[3]; for (int i = 4; i < a.Length; i++) want.Enqueue(a[i]);
    ShowInTaskbar = false; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.Manual; SetBounds(-3000, -3000, 200, 150); Opacity = 0;
    ((System.ComponentModel.ISupportInitialize)ax).BeginInit(); ax.Dock = DockStyle.Fill; Controls.Add(ax); ((System.ComponentModel.ISupportInitialize)ax).EndInit(); }
  protected override void OnLoad(EventArgs e) { base.OnLoad(e);
    ax.OnConnected += (s, x) => Log("connected");
    ax.OnLoginComplete += (s, x) => { logged = true; Log("login"); if (lost != DateTime.MinValue) { Log("reconnected after " + (DateTime.Now - lost).TotalSeconds.ToString("0.0") + "s"); lost = DateTime.MinValue; }
      while (want.Count > 0) Launch(want.Dequeue()); };   // programs start only when asked, never again on reconnect
    ax.OnRemoteProgramResult += (s, x) => Log("program " + x.bstrRemoteProgram + " result " + x.lError);
    ax.OnLogonError += (s, x) => Log("logonerror " + x.lError);
    ax.OnFatalError += (s, x) => Log("fatal " + x.errorCode);
    ax.OnAutoReconnecting2 += (s, x) => { if (lost == DateTime.MinValue) { lost = DateTime.Now; } Log("autoreconnecting " + x.attemptCount); };
    ax.OnAutoReconnected += (s, x) => { Log("autoreconnected after " + (DateTime.Now - lost).TotalSeconds.ToString("0.0") + "s"); lost = DateTime.MinValue; };
    ax.OnDisconnected += (s, x) => { logged = false; int ext = 0; try { ext = (int)ax.ExtendedDisconnectReason; } catch { } Log("disconnected " + x.discReason + " ext " + ext + " " + ax.GetErrorDescription((uint)x.discReason, (uint)ext).Replace("\r", " ").Replace("\n", " "));
      bool retry = giveUp; giveUp = false; bool final_ = !retry && (quit || ext == 11 || ext == 12 || ext == 2 || ext == 5 || x.discReason == 1 && ext == 0 || x.discReason == 2055 || x.discReason == 2825);
      if (final_) { Log("end"); BeginInvoke(new Action(Close)); return; }
      if (lost == DateTime.MinValue) lost = DateTime.Now; var t = new System.Windows.Forms.Timer { Interval = 1500 }; t.Tick += (q, w) => { t.Stop(); Go(); }; t.Start(); };
    if (!(Environment.GetEnvironmentVariable("GR_OPT") ?? "").Contains("nostdin")) new Thread(() => { string l; while ((l = Console.In.ReadLine()) != null) { var c = l.Trim(); BeginInvoke(new Action(() => Cmd(c))); } }) { IsBackground = true }.Start();
    ax.Server = host; ax.UserName = user; ax.DesktopWidth = Screen.PrimaryScreen.Bounds.Width; ax.DesktopHeight = Screen.PrimaryScreen.Bounds.Height; ax.ColorDepth = 32;
    var s9 = ax.AdvancedSettings9; s9.RDPPort = port; s9.ClearTextPassword = Environment.GetEnvironmentVariable("GR_PASS"); var opt = Environment.GetEnvironmentVariable("GR_OPT") ?? ""; s9.EnableCredSspSupport = !opt.Contains("nonla");
    s9.AuthenticationLevel = 1;   // refuse a server whose certificate is not trusted or does not match its name
    s9.EnableAutoReconnect = true; s9.MaxReconnectAttempts = 20; s9.keepAliveInterval = 10000; s9.RedirectClipboard = true; s9.RedirectPrinters = false; s9.RedirectDrives = false; if (opt.Contains("nored")) { s9.RedirectSmartCards = false; s9.RedirectPorts = false; s9.RedirectDevices = false; s9.RedirectPOSDevices = false; s9.AudioRedirectionMode = 2; s9.AudioCaptureRedirectionMode = false; s9.VideoPlaybackMode = 0; s9.BitmapPersistence = 0; }
    if (opt.Contains("nogw")) { ax.TransportSettings2.GatewayUsageMethod = 0; ax.TransportSettings2.GatewayProfileUsageMethod = 1; s9.NetworkConnectionType = 6; s9.BandwidthDetection = false; }
    var ns = (IMsRdpClientNonScriptable5)ax.GetOcx(); ns.PromptForCredentials = false; ns.AllowPromptingForCredentials = false; ns.PromptForCredsOnClient = false;
    ax.RemoteProgram2.RemoteProgramMode = !opt.Contains("desktop");   // GR_OPT is for diagnosis only
    Go(); }
  int tries, attempt; bool giveUp;
  // own watchdog: the control can sit 120 s in a stuck attempt, so give up earlier and retry; later attempts get more time for slow links
  void Go() { try { int me = ++attempt; int sec = ++tries == 1 ? 25 : 60; Log("connecting"); ax.Connect();
      var t = new System.Windows.Forms.Timer { Interval = sec * 1000 }; t.Tick += (q, w) => { t.Stop(); if (me == attempt && !logged && ax.Connected == 2) { Log("attempt stuck for " + sec + "s, retrying"); giveUp = true; ax.Disconnect(); } }; t.Start(); } catch (Exception e) { Log("connect error " + e.Message); } }
  void Launch(string alias) { Log("launch " + alias); try { ax.RemoteProgram2.ServerStartProgram(alias.Contains("\\") ? alias : "||" + alias, "", "", false, "", false); } catch (Exception e) { Log("launch error " + e.Message); } }
  void Cmd(string c) { if (c.StartsWith("launch ")) { if (logged) Launch(c.Substring(7)); else want.Enqueue(c.Substring(7)); } else if (c == "quit") { quit = true; if (ax.Connected != 0) ax.Disconnect(); else Close(); } }
  [STAThread] static void Main(string[] a) { Application.ThreadException += (s, e) => File.AppendAllText(a[3], "EXC " + e.Exception + Environment.NewLine); Application.Run(new Client(a)); }
}
