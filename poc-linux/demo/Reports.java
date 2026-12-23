import javax.swing.*;import java.awt.*;
public class Reports{public static void main(String[] a){SwingUtilities.invokeLater(()->{JFrame f=new JFrame("Demo Reports - "+System.getenv("USER"));JLabel l=new JLabel("تقرير المبيعات",0);l.setFont(new Font("DejaVu Sans",1,28));f.add(l);f.setBounds(500,420,360,180);f.setDefaultCloseOperation(3);f.setVisible(true);});}}
