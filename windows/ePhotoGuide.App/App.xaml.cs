using System.Globalization;
using System.IO;
using System.Windows;

namespace ePhotoGuide;

public partial class App : Application
{
    public static string ModelDirectory => Path.Combine(AppContext.BaseDirectory, "Model");
    public static string DemoDirectory => Path.Combine(AppContext.BaseDirectory, "Demo");

    /// <summary>One model for the whole app, loaded on first use.</summary>
    public static readonly Lazy<Task<Encoder>> Encoder = new(() => Task.Run(() => new Encoder(ModelDirectory)));

    /// <summary>The interface is Russian when Windows is, English otherwise.</summary>
    public static string L(string russian, string english) =>
        CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru" ? russian : english;

    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        // --self-test <search-cases.json> <report.txt> <screenshot.png>: checks this very build, used by CI.
        if (e.Args is ["--self-test", var cases, var report, var screenshot])
        {
            ShutdownMode = ShutdownMode.OnExplicitShutdown;
            Shutdown(await SelfTest.RunAsync(cases, report, screenshot));
            return;
        }
        DispatcherUnhandledException += (_, args) =>
        {
            MessageBox.Show(args.Exception.Message, "ePhotoGuide", MessageBoxButton.OK, MessageBoxImage.Error);
            args.Handled = true;
        };
        MainWindow = new MainWindow(Settings.Load());
        MainWindow.Show();
    }
}
