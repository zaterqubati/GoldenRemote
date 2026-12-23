import javax.swing.*;import javax.swing.table.*;import java.awt.*;import java.nio.file.*;
/** Stand-in for Onyx Pro: a normal multi-window desktop program that knows nothing about Golden Remote. */
public class Invoices{
  static int n=0;static final String U=System.getenv("USER");
  static void open(){int k=++n;JFrame f=new JFrame("Demo Accounting - "+U+" - window "+k);f.setLocation(60+(k-1)*90,60+(k-1)*110);
    DefaultTableModel m=new DefaultTableModel(new Object[]{"المبلغ","الصنف","رقم الفاتورة"},0);JTable t=new JTable(m);t.setRowHeight(26);
    JTextField tx=new JTextField(16);JLabel st=new JLabel("المستخدم: "+U+"   |   PID "+ProcessHandle.current().pid());JButton add=new JButton("حفظ"),nw=new JButton("نافذة جديدة");
    JComboBox<String> cb=new JComboBox<>(new String[]{"نقدي","آجل","شبكة","تحويل"});cb.setLightWeightPopupEnabled(false);
    add.addActionListener(e->{m.insertRow(0,new Object[]{"1500",tx.getText(),""+(1000+m.getRowCount()+1)});try{Files.writeString(Path.of(System.getenv("HOME"),"saved.txt"),tx.getText()+"\n",StandardOpenOption.CREATE,StandardOpenOption.APPEND);}catch(Exception x){st.setText(""+x);}tx.setText("");});
    nw.addActionListener(e->open());JPanel p=new JPanel(new FlowLayout(FlowLayout.LEFT));p.add(tx);p.add(add);p.add(nw);p.add(cb);f.add(p,"North");f.add(new JScrollPane(t));st.setBorder(BorderFactory.createEmptyBorder(6,8,6,8));f.add(st,"South");
    f.setDefaultCloseOperation(WindowConstants.DISPOSE_ON_CLOSE);f.setSize(560,300);f.setVisible(true);tx.requestFocus();}
  public static void main(String[] a){UIManager.put("Button.font",new Font("DejaVu Sans",0,14));for(String k:new String[]{"Label","Table","TableHeader","TextField","ComboBox"})UIManager.put(k+".font",new Font("DejaVu Sans",0,14));SwingUtilities.invokeLater(Invoices::open);}}
