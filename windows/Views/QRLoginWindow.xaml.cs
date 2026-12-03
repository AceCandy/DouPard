using System.IO;
using System.Windows;
using System.Windows.Media.Imaging;
using DouPard.Services;

namespace DouPard.Views;

public partial class QRLoginWindow : Window
{
    public event Action? RefreshRequested;
    public event Action? VerifyFallbackRequested;

    public QRLoginWindow()
    {
        InitializeComponent();
    }

    public void ApplyUpdate(QRLoginUpdate update)
    {
        Dispatcher.BeginInvoke(() =>
        {
            switch (update.Kind)
            {
                case QRStatusKind.Idle:
                case QRStatusKind.Loading:
                    QrImage.Visibility = Visibility.Collapsed;
                    StatusBox.Visibility = Visibility.Visible;
                    StatusText.Text = "正在获取二维码...";
                    break;

                case QRStatusKind.Ready:
                    var bmp = DecodeBase64Image(update.ImageBase64);
                    if (bmp != null)
                    {
                        QrImage.Source = bmp;
                        QrImage.Visibility = Visibility.Visible;
                        StatusBox.Visibility = Visibility.Collapsed;
                    }
                    else
                    {
                        QrImage.Visibility = Visibility.Collapsed;
                        StatusBox.Visibility = Visibility.Visible;
                        StatusText.Text = "二维码解析失败";
                    }
                    break;

                case QRStatusKind.Scanned:
                    QrImage.Visibility = Visibility.Collapsed;
                    StatusBox.Visibility = Visibility.Visible;
                    StatusText.Text = "已扫码，请在手机确认";
                    break;

                case QRStatusKind.Confirmed:
                    QrImage.Visibility = Visibility.Collapsed;
                    StatusBox.Visibility = Visibility.Visible;
                    StatusText.Text = "登录成功，正在同步账号...";
                    break;

                case QRStatusKind.Expired:
                case QRStatusKind.Failed:
                    QrImage.Visibility = Visibility.Collapsed;
                    StatusBox.Visibility = Visibility.Visible;
                    StatusText.Text = string.IsNullOrEmpty(update.Message) ? "二维码已失效，请刷新" : update.Message;
                    break;
            }
        });
    }

    private static BitmapImage? DecodeBase64Image(string raw)
    {
        try
        {
            var cleaned = raw.Replace("data:image/png;base64,", "").Replace("\n", "").Replace("\r", "");
            var bytes = Convert.FromBase64String(cleaned);
            using var ms = new MemoryStream(bytes);
            var bmp = new BitmapImage();
            bmp.BeginInit();
            bmp.CacheOption = BitmapCacheOption.OnLoad;
            bmp.StreamSource = ms;
            bmp.EndInit();
            bmp.Freeze();
            return bmp;
        }
        catch { return null; }
    }

    private void Refresh_Click(object sender, RoutedEventArgs e) => RefreshRequested?.Invoke();

    private void VerifyFallback_Click(object sender, RoutedEventArgs e)
    {
        VerifyFallbackRequested?.Invoke();
        Close();
    }
}
