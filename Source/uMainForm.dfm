object frmMain: TfrmMain
  Left = 0
  Top = 0
  Caption = 'ExtraerSysmac v2.3 - Extractor y analisis Sysmac Studio'
  ClientHeight = 466
  ClientWidth = 734
  Color = clBtnFace
  Constraints.MinHeight = 500
  Constraints.MinWidth = 750
  Font.Charset = DEFAULT_CHARSET
  Font.Color = clWindowText
  Font.Height = -12
  Font.Name = 'Segoe UI'
  Font.Style = []
  Position = poScreenCenter
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  OnCloseQuery = FormCloseQuery
  TextHeight = 15
  object pnlTop: TPanel
    Left = 0
    Top = 0
    Width = 734
    Height = 145
    Align = alTop
    BevelOuter = bvNone
    TabOrder = 0
    DesignSize = (
      734
      145)
    object lblArchivo: TLabel
      Left = 16
      Top = 16
      Width = 81
      Height = 15
      Caption = 'Archivo .smc2:'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -12
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object lblCarpeta: TLabel
      Left = 16
      Top = 65
      Width = 79
      Height = 15
      Caption = 'Carpeta salida:'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -12
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object edtArchivo: TEdit
      Left = 130
      Top = 13
      Width = 517
      Height = 23
      Anchors = [akLeft, akTop, akRight]
      ReadOnly = True
      TabOrder = 0
      TextHint = 'Seleccionar archivo .smc2...'
    end
    object btnExaminar: TButton
      Left = 653
      Top = 12
      Width = 70
      Height = 25
      Anchors = [akTop, akRight]
      Caption = 'Examinar'
      TabOrder = 1
      OnClick = btnExaminarClick
    end
    object edtCarpeta: TEdit
      Left = 130
      Top = 62
      Width = 517
      Height = 23
      Anchors = [akLeft, akTop, akRight]
      ReadOnly = False
      TabOrder = 2
      TextHint = 'Misma carpeta del archivo .smc2'
    end
    object btnCarpeta: TButton
      Left = 653
      Top = 61
      Width = 70
      Height = 25
      Anchors = [akTop, akRight]
      Caption = 'Cambiar'
      TabOrder = 3
      OnClick = btnCarpetaClick
    end
    object btnExtraer: TButton
      Left = 16
      Top = 100
      Width = 160
      Height = 32
      Caption = 'Extraer proyecto'
      Font.Charset = DEFAULT_CHARSET
      Font.Color = clWindowText
      Font.Height = -12
      Font.Name = 'Segoe UI'
      Font.Style = [fsBold]
      ParentFont = False
      TabOrder = 4
      OnClick = btnExtraerClick
    end
    object btnAbrirCarpeta: TButton
      Left = 190
      Top = 100
      Width = 160
      Height = 32
      Caption = 'Abrir carpeta salida'
      Enabled = False
      TabOrder = 5
      OnClick = btnAbrirCarpetaClick
    end
    object ProgressBar: TProgressBar
      Left = 370
      Top = 106
      Width = 353
      Height = 20
      Anchors = [akLeft, akTop, akRight]
      TabOrder = 6
    end
    object chkCreaCarpeta: TCheckBox
      Left = 130
      Top = 42
      Width = 191
      Height = 17
      Caption = 'Crear carpeta autom'#225'tica'
      Checked = True
      State = cbChecked
      TabOrder = 7
      OnClick = chkCreaCarpetaClick
    end
  end
  object pnlOpciones: TPanel
    Left = 0
    Top = 145
    Width = 734
    Height = 75
    Align = alTop
    BevelOuter = bvNone
    TabOrder = 1
    object gbOpciones: TGroupBox
      Left = 8
      Top = 0
      Width = 718
      Anchors = [akLeft, akTop, akRight]
      Height = 70
      Caption = '         Ficheros a generar '
      TabOrder = 0
      object chkVariablesCSV: TCheckBox
        Left = 16
        Top = 20
        Width = 150
        Height = 17
        Caption = 'Variables (.csv)'
        Checked = True
        State = cbChecked
        TabOrder = 0
      end
      object chkCodigoFuente: TCheckBox
        Left = 16
        Top = 44
        Width = 150
        Height = 17
        Caption = 'Codigo fuente (.txt)'
        Checked = True
        State = cbChecked
        TabOrder = 1
      end
      object chkEstructurasDatos: TCheckBox
        Left = 200
        Top = 20
        Width = 150
        Height = 17
        Caption = 'Estructuras DUT'
        Checked = True
        State = cbChecked
        TabOrder = 2
      end
      object chkMapaIO: TCheckBox
        Left = 200
        Top = 44
        Width = 150
        Height = 17
        Caption = 'Mapa I/O Hardware'
        Checked = True
        State = cbChecked
        TabOrder = 3
      end
      object chkEstructuraPOUs: TCheckBox
        Left = 390
        Top = 20
        Width = 150
        Height = 17
        Caption = 'Estructura POUs'
        Checked = True
        State = cbChecked
        TabOrder = 4
      end
      object chkConexionesFB: TCheckBox
        Left = 390
        Top = 44
        Width = 150
        Height = 17
        Caption = 'Conexiones FB'
        Checked = True
        State = cbChecked
        TabOrder = 5
      end
      object chkConfigPLC: TCheckBox
        Left = 570
        Top = 20
        Width = 150
        Height = 17
        Caption = 'Configuracion PLC'
        Checked = True
        State = cbChecked
        TabOrder = 6
      end
      object chkSelTodos: TCheckBox
        Left = 16
        Top = 0
        Width = 31
        Height = 17
        Checked = True
        State = cbChecked
        TabOrder = 7
        OnClick = chkSelTodosClick
      end
      object chkAnalisis: TCheckBox
        Left = 570
        Top = 44
        Width = 140
        Height = 17
        Caption = 'Analisis (.json/.md)'
        Checked = True
        State = cbChecked
        TabOrder = 8
      end
    end
  end
  object memoLog: TMemo
    Left = 0
    Top = 220
    Width = 734
    Height = 221
    Align = alClient
    Font.Charset = DEFAULT_CHARSET
    Font.Color = clWindowText
    Font.Height = -12
    Font.Name = 'Consolas'
    Font.Style = []
    ParentFont = False
    ReadOnly = True
    ScrollBars = ssVertical
    TabOrder = 2
  end
  object StatusBar: TStatusBar
    Left = 0
    Top = 441
    Width = 734
    Height = 25
    Panels = <
      item
        Text = 'Listo'
        Width = 250
      end
      item
        Width = 250
      end
      item
        Width = 200
      end>
  end
  object dlgAbrir: TOpenDialog
    Filter = 'Sysmac Studio (*.smc2)|*.smc2|Todos (*.*)|*.*'
    Title = 'Seleccionar archivo Sysmac Studio'
    Left = 640
    Top = 8
  end
end
