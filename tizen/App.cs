using Tizen.Flutter.Embedding;
using Tizen.System;

namespace Runner
{
    public class App : FlutterApplication
    {
        protected override void OnCreate()
        {
            if (Information.TryGetValue("http://tizen.org/feature/screen.width", out int width) && width > 0)
            {
                UserPixelRatio = global::System.Math.Min(global::System.Math.Max(width / 960.0, 1.0), 2.0);
            }

            if (Information.TryGetValue("http://tizen.org/feature/platform.version", out string version) && version.StartsWith("6.5"))
            {
                IsWindowTransparent = true;
            }

            base.OnCreate();

            GeneratedPluginRegistrant.RegisterPlugins(this);
        }

        static void Main(string[] args)
        {
            var app = new App();
            app.Run(args);
        }
    }
}
