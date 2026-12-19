object FormMain: TFormMain
  Left = 0
  Top = 0
  Caption = 'Delphi.LibZstd - simple demo'
  ClientHeight = 469
  ClientWidth = 1328
  Color = clBtnFace
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -12
  Font.Name = 'Segoe UI'
  Font.Style = []
  OnCloseQuery = FormCloseQuery
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  DesignSize = (
    1328
    469)
  TextHeight = 15
  object LabelCompressionLevel: TLabel
    Left = 20
    Top = 57
    Width = 97
    Height = 15
    Caption = 'Compression level: 3'
  end
  object LabelThreadCount: TLabel
    Left = 20
    Top = 131
    Width = 71
    Height = 15
    Caption = 'Thread count'
  end
  object EditFileName: TEdit
    Left = 8
    Top = 20
    Width = 1191
    Height = 23
    Anchors = [akLeft, akTop, akRight]
    TabOrder = 0
  end
  object ButtonCompress: TButton
    Left = 1205
    Top = 19
    Width = 115
    Height = 25
    Anchors = [akTop, akRight]
    Caption = 'Compress'
    TabOrder = 1
    OnClick = ButtonCompressClick
  end
  object TrackBarCompressionLevel: TTrackBar
    Left = 8
    Top = 78
    Width = 1191
    Height = 45
    Anchors = [akLeft, akTop, akRight]
    Max = 22
    Min = 1
    PageSize = 1
    Position = 3
    TabOrder = 2
    OnChange = TrackBarCompressionLevelChange
  end
  object TrackBarThreadCount: TTrackBar
    Left = 8
    Top = 152
    Width = 1191
    Height = 45
    Anchors = [akLeft, akTop, akRight]
    Max = 4
    PageSize = 1
    TabOrder = 3
    OnChange = TrackBarThreadCountChange
  end
  object MemoLog: TMemo
    Left = 8
    Top = 217
    Width = 1312
    Height = 234
    Anchors = [akLeft, akTop, akRight, akBottom]
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clWindowText
    Font.Height = -13
    Font.Name = 'Consolas'
    Font.Style = []
    ParentFont = False
    TabOrder = 4
  end
  object ButtonBenchmark: TButton
    Left = 1205
    Top = 50
    Width = 115
    Height = 25
    Anchors = [akTop, akRight]
    Caption = 'Benchmark'
    TabOrder = 5
    OnClick = ButtonBenchmarkClick
  end
  object ButtonCancel: TButton
    Left = 1205
    Top = 81
    Width = 115
    Height = 25
    Anchors = [akTop, akRight]
    Caption = 'Cancel'
    Enabled = False
    TabOrder = 6
    OnClick = ButtonCancelClick
  end
end
