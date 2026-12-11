using System.Drawing;
using System.Windows.Forms;
namespace Rick
{
    internal sealed partial class Buddy
    {
        private Button tempHosted;
        partial void AddPanelSections(PanelModel model)
        {
            if (tempHosted == null) { tempHosted = new Button(); tempHosted.Text = "Hosted control"; tempHosted.BackColor = Color.LightSteelBlue; }
            model.Sections.Add(new ControlSection("temp", tempHosted, 40));
            model.Links.Add(new[] { "room", "Room" });
        }
        partial void PanelAction(string action, ref bool handled)
        {
            if (action == "room") { handled = true; Say("Room pressed.", 3); }
        }
    }
}
