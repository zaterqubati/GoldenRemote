// Golden Remote client for Windows: sign in, see only the permitted programs, open them as ordinary windows.
// Needs .NET Framework 4.7.2 (part of Windows 10, 11 and Server 2019). Build with build.ps1.
using System; using System.Collections.Generic; using System.Drawing; using System.IO; using System.Net; using System.Text; using System.Threading.Tasks; using System.Web.Script.Serialization; using System.Windows.Forms; using AxMSTSCLib; using Microsoft.Win32; using MSTSCLib;

class ApiError : Exception { public readonly string Code; public ApiError(string code) : base(code) { Code = code; } }

class Api {
  public string Server = "", Token = ""; static readonly JavaScriptSerializer J = new JavaScriptSerializer { MaxJsonLength = 32 << 20 };
  public Task<Dictionary<string, object>> Send(string method, string path, object data) { return Task.Run(() => {
      var r = (HttpWebRequest)WebRequest.Create("https://" + Server + path); r.Method = method; r.Timeout = r.ReadWriteTimeout = 20000; r.Proxy = null;
      if (Token != "") r.Headers["Authorization"] = "Bearer " + Token;
      try {
        if (data != null) { r.ContentType = "application/json"; var b = Encoding.UTF8.GetBytes(J.Serialize(data)); using (var s = r.GetRequestStream()) s.Write(b, 0, b.Length); }
        using (var a = r.GetResponse()) return Read(a);
      } catch (WebException e) {
        if (e.Status == WebExceptionStatus.TrustFailure) throw new ApiError("trust");
        if (e.Response == null) throw new ApiError("network");
        Dictionary<string, object> d; try { d = Read(e.Response); } catch { throw new ApiError("network"); }
        throw new ApiError(d.ContainsKey("error") ? (string)d["error"] : "network");
      } }); }
  static Dictionary<string, object> Read(WebResponse a) { using (var s = new StreamReader(a.GetResponseStream(), Encoding.UTF8)) return J.Deserialize<Dictionary<string, object>>(s.ReadToEnd()); }
}

// The Windows session on the server. Its programs appear as separate local windows (RemoteApp).
class Session : Form {
  readonly AxMsRdpClient9NotSafeForScripting ax = new AxMsRdpClient9NotSafeForScripting(); readonly Queue<string> want = new Queue<string>();
  public event Action<string> State; public Func<string, Task<string>> Ticket; public event Action<string> Problem;
  bool ready, quit, giveUp, dropped; int tries, attempt; string program = "golden";
  public bool Active { get; private set; }
  public Session() { ShowInTaskbar = false; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.Manual; SetBounds(-3000, -3000, 200, 150); Opacity = 0;
    ((System.ComponentModel.ISupportInitialize)ax).BeginInit(); ax.Dock = DockStyle.Fill; Controls.Add(ax); ((System.ComponentModel.ISupportInitialize)ax).EndInit(); }
  void Say(string s) { var h = State; if (h != null) h(s); }
  public void Begin(string host, int port, string user, string password, string remoteProgram) {
    program = remoteProgram; Active = true; Show();
    ax.OnLoginComplete += (s, e) => { ready = true; dropped = false; tries = 1; Say("ready"); Flush(); };   // a reconnect never starts a program twice: only Flush does, once per click
    ax.OnRemoteProgramResult += (s, e) => { if ((int)e.lError != 0) Problem("start"); else Say("ready"); };
    ax.OnAutoReconnecting2 += (s, e) => { ready = false; dropped = true; Say("reconnecting"); };
    ax.OnAutoReconnected += (s, e) => { ready = true; dropped = false; Say("ready"); Flush(); };
    ax.OnDisconnected += (s, e) => { ready = false; int ext = 0; try { ext = (int)ax.ExtendedDisconnectReason; } catch { }
      bool retry = giveUp; giveUp = false;
      if (quit) { Active = false; return; }
      if (e.discReason == 2055 || e.discReason == 2825) { End("password"); return; }
      if (!retry && ext == 5) { End("elsewhere"); return; }                                  // signed in from another computer
      if (!retry && (ext == 11 || ext == 12 || ext == 2 || (e.discReason == 1 && ext == 0))) { End("ended"); return; }   // last program was closed
      dropped = true; Say("reconnecting"); var t = new Timer { Interval = 1500 }; t.Tick += (q, w) => { t.Stop(); t.Dispose(); if (!quit) Go(); }; t.Start(); };
    ax.Server = host; ax.UserName = user; ax.DesktopWidth = Screen.PrimaryScreen.Bounds.Width; ax.DesktopHeight = Screen.PrimaryScreen.Bounds.Height; ax.ColorDepth = 32;
    var a = ax.AdvancedSettings9; a.RDPPort = port; a.ClearTextPassword = password; a.EnableCredSspSupport = true;
    a.AuthenticationLevel = 1;   // refuse a server that cannot prove its name
    a.EnableAutoReconnect = true; a.MaxReconnectAttempts = 20; a.keepAliveInterval = 10000; a.RedirectClipboard = true; a.RedirectPrinters = true; a.RedirectDrives = false; a.RedirectSmartCards = false; a.RedirectPorts = false; a.RedirectDevices = false;
    var n = (IMsRdpClientNonScriptable5)ax.GetOcx(); n.PromptForCredentials = false; n.AllowPromptingForCredentials = false; n.PromptForCredsOnClient = false; n.UseMultimon = false;
    ax.RemoteProgram2.RemoteProgramMode = true; Say(AudioStopped() ? "audio" : "connecting"); Go(); }
  // the Windows remote control waits 2 minutes for an audio service that should run but does not
  static bool AudioStopped() { try { using (var s = new System.ServiceProcess.ServiceController("Audiosrv")) return s.StartType == System.ServiceProcess.ServiceStartMode.Automatic && s.Status != System.ServiceProcess.ServiceControllerStatus.Running; } catch { return false; } }
  void End(string why) { Active = false; want.Clear(); Say(why); }
  void Go() { int me = ++attempt, sec = ++tries == 1 ? 25 : 60; try { ax.Connect(); } catch { End("ended"); return; }
    var t = new Timer { Interval = sec * 1000 }; t.Tick += (q, w) => { t.Stop(); t.Dispose(); if (me == attempt && !ready && ax.Connected == 2) { giveUp = true; ax.Disconnect(); } }; t.Start(); }
  public void Open(string app) { want.Enqueue(app); if (ready) Flush(); }
  async void Flush() { while (ready && want.Count > 0) { var app = want.Dequeue(); try { var t = await Ticket(app); if (ready) ax.RemoteProgram2.ServerStartProgram("||" + program, "", "", false, t, false); else want.Enqueue(app); } catch (ApiError e) { Problem(e.Code); } } }
  public void Quit() { quit = true; try { if (ax.Connected != 0) ax.Disconnect(); } catch { } }
}

class Main_ : Form {
  static readonly Color Ink = Color.FromArgb(20, 38, 58), Soft = Color.FromArgb(81, 101, 122), Page = Color.FromArgb(233, 238, 243), Brass = Color.FromArgb(168, 116, 26), Red = Color.FromArgb(169, 47, 39), Green = Color.FromArgb(23, 120, 77);
  static readonly Color[] Tiles = { Color.FromArgb(31, 95, 139), Color.FromArgb(122, 75, 140), Color.FromArgb(35, 112, 90), Color.FromArgb(147, 81, 42), Color.FromArgb(74, 90, 143), Color.FromArgb(128, 64, 90) };
  static readonly Dictionary<string, string> Err = new Dictionary<string, string> {
    { "login", "اسم الحساب أو كلمة المرور غير صحيحة." }, { "locked", "محاولات خاطئة كثيرة. انتظر 5 دقائق ثم حاول." }, { "network", "لا يمكن الوصول إلى الخادم. تأكد من الإنترنت واسم الخادم." }, { "trust", "هوية الخادم غير موثوقة. لا تكمل، وأبلغ مسؤول النظام." },
    { "session", "انتهت مدة الدخول. اخرج ثم ادخل مرة أخرى." }, { "not_allowed", "لم يعد هذا البرنامج مسموحاً لك." }, { "already_open", "البرنامج مفتوح عندك. ابحث عن نافذته في شريط المهام." }, { "start", "تعذر فتح البرنامج على الخادم. أبلغ مسؤول النظام." } };
  static readonly Dictionary<string, string> States = new Dictionary<string, string> {
    { "connecting", "جارٍ فتح جلستك على الخادم..." }, { "audio", "خدمة الصوت في Windows متوقفة على جهازك، لذلك قد يتأخر أول اتصال دقيقتين." }, { "ready", "متصل" }, { "reconnecting", "انقطع الاتصال. جارٍ إعادة الاتصال، وعملك محفوظ في جلستك على الخادم." }, { "ended", "" }, { "elsewhere", "فُتحت جلستك من جهاز آخر." }, { "password", "رفض الخادم كلمة المرور. اخرج ثم ادخل مرة أخرى." } };
  readonly Api api = new Api(); Session ses; string account, password, host, program; int port; bool busy;
  readonly TextBox server = Box(), user = Box(), pass = Box(); readonly Label msg = new Label { ForeColor = Red, Dock = DockStyle.Fill, AutoSize = true, MaximumSize = new Size(330, 0) }, status = new Label { Dock = DockStyle.Bottom, Height = 44, TextAlign = ContentAlignment.MiddleLeft, Padding = new Padding(16, 0, 16, 0), BackColor = Color.White };
  readonly Button enter = new Button { Text = "دخول", Dock = DockStyle.Top, Height = 44, BackColor = Ink, ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
  static TextBox Box() { return new TextBox { Dock = DockStyle.Fill, RightToLeft = RightToLeft.No, Margin = new Padding(3, 0, 3, 12) }; }

  static Icon Mark() { using (var b = new Bitmap(32, 32)) { using (var g = Graphics.FromImage(b)) using (var q = new SolidBrush(Brass)) { g.FillRectangle(q, 1, 3, 30, 26); g.FillRectangle(Brushes.White, 5, 11, 22, 14); } return Icon.FromHandle(b.GetHicon()); } }

  Main_() { Text = "Golden Remote"; Icon = Mark(); Font = new Font("Segoe UI", 11F); BackColor = Page; ForeColor = Ink; RightToLeft = RightToLeft.Yes; RightToLeftLayout = true; ClientSize = new Size(460, 520); MinimumSize = new Size(400, 460); StartPosition = FormStartPosition.CenterScreen; AutoScaleMode = AutoScaleMode.Dpi;
    pass.UseSystemPasswordChar = true; enter.Click += (s, e) => SignIn(); AcceptButton = enter;
    using (var k = Registry.CurrentUser.OpenSubKey(@"Software\GoldenRemote")) if (k != null) { server.Text = k.GetValue("Server") as string ?? ""; user.Text = k.GetValue("User") as string ?? ""; }
    var f = Path.Combine(Application.StartupPath, "server.txt"); if (server.Text == "" && File.Exists(f)) server.Text = File.ReadAllText(f).Trim();   // written by the installer
    FormClosing += (s, e) => { if (ses != null && ses.Active && e.CloseReason == CloseReason.UserClosing && MessageBox.Show(this, "تختفي نوافذ برامجك من هذا الجهاز وتبقى مفتوحة على الخادم. ترجع كما هي عند دخولك مرة أخرى.", "الخروج من Golden Remote؟", MessageBoxButtons.OKCancel, MessageBoxIcon.Question, MessageBoxDefaultButton.Button1, MessageBoxOptions.RightAlign | MessageBoxOptions.RtlReading) != DialogResult.OK) e.Cancel = true; else Leave_(); };
    server.AccessibleName = "اسم الخادم"; user.AccessibleName = "الحساب"; pass.AccessibleName = "كلمة المرور"; status.AccessibleName = null; ShowLogin(); }

  void ShowLogin() { Controls.Clear(); AcceptButton = enter;
    var t = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(44, 28, 44, 20), ColumnCount = 1, AutoScroll = true };
    t.Controls.Add(new Label { Text = "Golden Remote", Font = new Font("Segoe UI", 20F, FontStyle.Bold), AutoSize = true, Margin = new Padding(3, 0, 3, 18) });
    foreach (var p in new[] { Tuple.Create("اسم الخادم", server), Tuple.Create("الحساب", user), Tuple.Create("كلمة المرور", pass) }) { t.Controls.Add(new Label { Text = p.Item1, AutoSize = true }); t.Controls.Add(p.Item2); }
    t.Controls.Add(msg); t.Controls.Add(enter); Controls.Add(t); (server.Text == "" ? server : user.Text == "" ? user : pass).Select(); }

  static string Why(string code) { string s; return Err.TryGetValue(code, out s) ? s : "لم يكتمل الطلب. حاول مرة أخرى."; }

  async void SignIn() { if (server.Text.Trim() == "" || user.Text.Trim() == "" || pass.Text == "") { msg.Text = "اكتب اسم الخادم والحساب وكلمة المرور."; return; }
    if (busy) return; busy = true; msg.Text = ""; enter.Text = "جارٍ الدخول...";   // not disabled: Windows would draw its text dark on dark
    try { api.Token = ""; api.Server = server.Text.Trim().Contains(":") ? server.Text.Trim() : server.Text.Trim() + ":8443";
      var d = await api.Send("POST", "/api/login", new { user = user.Text.Trim(), password = pass.Text });
      api.Token = (string)d["token"]; account = (string)d["account"]; password = pass.Text; host = (string)d["rdpHost"]; port = Convert.ToInt32(d["rdpPort"]); program = (string)d["remoteProgram"]; pass.Clear();
      using (var k = Registry.CurrentUser.CreateSubKey(@"Software\GoldenRemote")) { k.SetValue("Server", server.Text.Trim()); k.SetValue("User", user.Text.Trim()); }   // never the password
      ShowApps(d); if (Convert.ToInt32(d["open"]) > 0) Connect();   // programs left open earlier come back by themselves
    } catch (ApiError e) { msg.Text = Why(e.Code); } finally { busy = false; enter.Text = "دخول"; } }

  void ShowApps(Dictionary<string, object> d) { Controls.Clear(); AcceptButton = null;
    var head = new TableLayoutPanel { Dock = DockStyle.Top, Height = 64, ColumnCount = 2, BackColor = Color.White, Padding = new Padding(16, 10, 16, 8) }; head.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100)); head.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
    head.Controls.Add(new Label { Text = (string)d["display"], Font = new Font(Font, FontStyle.Bold), AutoSize = true, Anchor = AnchorStyles.Left }, 0, 0); var exit = new Button { Text = "خروج", AutoSize = true, FlatStyle = FlatStyle.Flat }; exit.Click += (s, e) => { Leave_(); msg.Text = ""; ShowLogin(); }; head.Controls.Add(exit, 1, 0);
    var grid = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoScroll = true, Padding = new Padding(16) }; var list = (System.Collections.ArrayList)d["apps"];
    foreach (Dictionary<string, object> a in list) { var id = (string)a["id"]; var b = new Button { Text = (string)a["name"], Image = Icon_((string)a["name"], (string)a["icon"]), TextImageRelation = TextImageRelation.ImageAboveText, Size = new Size(126, 126), FlatStyle = FlatStyle.Flat, BackColor = Color.White, Margin = new Padding(6), AccessibleName = "فتح " + a["name"] }; b.FlatAppearance.BorderColor = Color.FromArgb(201, 211, 221); b.Click += (s, e) => Open_(id, b); grid.Controls.Add(b); }
    if (list.Count == 0) grid.Controls.Add(new Label { Text = "لا توجد برامج مسموحة لك بعد. اطلبها من مسؤول النظام.", AutoSize = true, MaximumSize = new Size(380, 0) });
    status.Text = "اضغط البرنامج لفتحه."; status.ForeColor = Soft; Controls.Add(grid); Controls.Add(head); Controls.Add(status); }

  static Image Icon_(string name, string data) { try { if (data.StartsWith("data:image/")) using (var m = new MemoryStream(Convert.FromBase64String(data.Substring(data.IndexOf(',') + 1)))) using (var i = Image.FromStream(m)) return new Bitmap(i, 52, 52); } catch { }
    var b = new Bitmap(52, 52); int h = 0; foreach (char c in name) h += c; var n = name.Trim(); if (n.StartsWith("ال") && n.Length > 2) n = n.Substring(2);
    using (var g = Graphics.FromImage(b)) using (var f = new Font("Segoe UI", 20F, FontStyle.Bold)) using (var q = new SolidBrush(Tiles[h % Tiles.Length])) { g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAlias; g.FillRectangle(q, 0, 0, 52, 52); g.DrawString(n.Substring(0, 1), f, Brushes.White, new RectangleF(0, 0, 52, 52), new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center }); } return b; }

  void Status(string s) { string t; if (!States.TryGetValue(s, out t)) t = s; if (t == "") t = "اضغط البرنامج لفتحه."; status.Text = t; status.ForeColor = s == "ready" ? Green : s == "reconnecting" ? Brass : s == "password" || s == "elsewhere" ? Red : Soft; }
  void Problem(string code) { status.Text = Why(code); status.ForeColor = Red; }
  void Connect() { if (ses != null) { if (ses.Active) return; ses.Dispose(); }
    ses = new Session(); ses.State += Status; ses.Problem += Problem; ses.Ticket = async app => (string)(await api.Send("POST", "/api/launch", new { app = app }))["ticket"]; ses.Begin(host, port, account, password, program); }
  void Open_(string id, Button b) { Connect(); ses.Open(id); b.Enabled = false; var t = new Timer { Interval = 2500 }; t.Tick += (s, e) => { t.Stop(); t.Dispose(); if (!b.IsDisposed) b.Enabled = true; }; t.Start(); }   // a double click opens one copy
  void Leave_() { if (ses != null) { ses.Quit(); ses = null; } password = null; if (api.Token != "") { api.Send("POST", "/api/logout", new { }).ContinueWith(x => { var ignore = x.Exception; }); api.Token = ""; } }

  [STAThread] static void Main() { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; Application.EnableVisualStyles(); Application.SetCompatibleTextRenderingDefault(false); Application.Run(new Main_()); }
}
