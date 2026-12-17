using System;
using System.Globalization;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Media;
using RedCast.Core;

namespace RedCast.UI;

public sealed class BoolToVis : IValueConverter
{
    public bool Invert { get; set; }
    public object Convert(object value, Type t, object p, CultureInfo c)
    {
        bool b = value is bool v && v;
        if (Invert) b = !b;
        return b ? Visibility.Visible : Visibility.Collapsed;
    }
    public object ConvertBack(object value, Type t, object p, CultureInfo c) => Binding.DoNothing;
}

public sealed class TextToVis : IValueConverter
{
    public object Convert(object value, Type t, object p, CultureInfo c) =>
        string.IsNullOrEmpty(value as string) ? Visibility.Collapsed : Visibility.Visible;
    public object ConvertBack(object value, Type t, object p, CultureInfo c) => Binding.DoNothing;
}

public sealed class SpeakerBrush : IValueConverter
{
    // The interviewer is tagged in the on-air red, «Я» in the muted role.
    static readonly Brush Interviewer = new SolidColorBrush(Color.FromRgb(0xFF, 0x55, 0x63));
    static readonly Brush Me = new SolidColorBrush(Color.FromRgb(0x9A, 0x9F, 0xAB));
    public object Convert(object value, Type t, object p, CultureInfo c) => value is true ? Interviewer : Me;
    public object ConvertBack(object value, Type t, object p, CultureInfo c) => Binding.DoNothing;
}

