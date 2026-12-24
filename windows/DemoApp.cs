// Stand-in for Onyx Pro: an ordinary Windows program that knows nothing about Golden Remote.
using System; using System.Drawing; using System.IO; using System.Windows.Forms;
class DemoApp : Form { static int n; readonly TextBox t = new TextBox { Left = 12, Top = 14, Width = 220 }; readonly ListBox l = new ListBox { Left = 12, Top = 52, Width = 520, Height = 150 };
  DemoApp() { int k = ++n; Text = "GR Demo - " + Environment.UserName + " - window " + k; StartPosition = FormStartPosition.Manual; int i = 0; var u = Environment.UserName; if (u.StartsWith("gr_load")) i = int.Parse(u.Substring(7)); SetBounds(60 + i * 28 + (k - 1) * 120, 60 + i * 28 + (k - 1) * 130, 570, 290); Font = new Font("Tahoma", 10);
    var s = new Button { Text = "حفظ &S", Left = 245, Top = 12, Width = 90, Height = 28 }; s.Click += (o, e) => { l.Items.Insert(0, "فاتورة " + (1001 + l.Items.Count) + "   " + t.Text); File.AppendAllText(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "saved.txt"), t.Text + "\r\n"); t.Clear(); t.Focus(); };
    var w = new Button { Text = "نافذة جديدة &N", Left = 342, Top = 12, Width = 110, Height = 28 }; w.Click += (o, e) => new DemoApp().Show();
    var c = new ComboBox { Left = 460, Top = 14, Width = 75, DropDownStyle = ComboBoxStyle.DropDownList }; c.Items.AddRange(new object[] { "نقدي", "آجل", "شبكة" }); c.SelectedIndex = 0;
    var st = new Label { Left = 12, Top = 215, Width = 520, Text = "المستخدم: " + Environment.UserName + "   PID " + System.Diagnostics.Process.GetCurrentProcess().Id + "   Session " + System.Diagnostics.Process.GetCurrentProcess().SessionId };
    Controls.AddRange(new Control[] { t, s, w, c, l, st }); FormClosed += (o, e) => { if (Application.OpenForms.Count == 0) Application.Exit(); }; }
  [STAThread] static void Main() { Application.EnableVisualStyles(); new DemoApp().Show(); Application.Run(); } }
