using System.Drawing;
using System.Windows.Forms;
using System.Windows.Forms.Automation;

namespace Spellify.App;

internal static class Ui
{
    /// <summary>A one-column layout. Controls are read and tabbed through in the order they are added.</summary>
    public static TableLayoutPanel Column(Form form, params (Control Control, float Share)[] rows)
    {
        var table = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 1, RowCount = rows.Length, Padding = new Padding(12),
        };
        table.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        for (var i = 0; i < rows.Length; i++)
        {
            var (control, share) = rows[i];
            table.RowStyles.Add(share > 0 ? new RowStyle(SizeType.Percent, share) : new RowStyle(SizeType.AutoSize));
            control.TabIndex = i;
            if (share > 0) control.Dock = DockStyle.Fill;
            else if (control is not System.Windows.Forms.Button) control.Anchor = AnchorStyles.Left | AnchorStyles.Right;
            else control.Anchor = AnchorStyles.Left;
            table.Controls.Add(control, 0, i);
        }
        form.Controls.Add(table);
        return table;
    }

    public static Label Label(string text) => new() { Text = text, AutoSize = true };

    public static Button Button(string text) => new() { Text = text, AutoSize = true, MinimumSize = new Size(90, 28) };

    /// <summary>Has a screen reader speak a message.</summary>
    public static void Announce(Control source, string message)
    {
        if (!source.IsHandleCreated) return;
        source.AccessibilityObject.RaiseAutomationNotification(AutomationNotificationKind.ActionCompleted,
            AutomationNotificationProcessing.ImportantMostRecent, message);
    }
}
