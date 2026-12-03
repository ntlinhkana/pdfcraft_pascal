unit pcoffice;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, pcbase, pcdocument, pcrenderpipe;

function ExportOffice(Doc: TPdfDocument; Renderer: TPdfRenderClient; const Kind, HtmlMode: string;
  out Warnings: TStringArray; Cancelled: TRenderCancelled = nil): TBytes;

implementation

uses Classes, Types, Math, Base64, pccontent, pcraster, pczip;

const
  Declaration = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  OfficeRel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  OfficeTypes = 'application/vnd.openxmlformats-officedocument.';
  RelOpen = '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">';
  TypesOpen = '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
    '<Default Extension="xml" ContentType="application/xml"/>' +
    '<Default Extension="png" ContentType="image/png"/>';
  WordNS = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  SlideNS = 'http://schemas.openxmlformats.org/presentationml/2006/main';
  DrawingNS = 'http://schemas.openxmlformats.org/drawingml/2006/main';
  PictureNS = 'http://schemas.openxmlformats.org/drawingml/2006/picture';
  WordDrawingNS = 'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing';
  MaxExportPages = 1000;
  MaxOfficeXml = 64 * 1024 * 1024;

type
  TTextPart = class(TMemoryStream)
    procedure Add(const Value: RawByteString);
    function Content: RawByteString;
  end;

procedure TTextPart.Add(const Value: RawByteString);
begin
  if Size + Length(Value) > MaxOfficeXml then raise EPdf.Create('The document exceeds the Office export text limit');
  if Value <> '' then WriteBuffer(Value[1], Length(Value));
end;

function TTextPart.Content: RawByteString;
begin
  SetString(Result, PAnsiChar(Memory), Size);
end;

function Xml(const S: string): RawByteString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    case S[I] of
      '&': Result := Result + '&amp;';
      '<': Result := Result + '&lt;';
      '>': Result := Result + '&gt;';
      '"': Result := Result + '&quot;';
      #0..#8, #11, #12, #14..#31: ;
      else Result := Result + S[I];
    end;
end;

function Relationship(const Id, Kind, Target: string): RawByteString;
begin
  Result := '<Relationship Id="' + Id + '" Type="' + OfficeRel + '/' + Kind + '" Target="' + Target + '"/>';
end;

function OverrideType(const Path, Kind: string): RawByteString;
begin
  Result := '<Override PartName="/' + Path + '" ContentType="' + OfficeTypes + Kind + '+xml"/>';
end;

function DrawingSize(Points: Double): string;
begin
  Result := IntToStr(Max(Int64(1), Round(Points * 12700)));
end;

function HeadingLevel(Size, Typical: Double): Integer;
begin
  if Size >= Typical * 1.8 then Result := 1
  else if Size >= Typical * 1.35 then Result := 2
  else Result := 0;
end;

function BodySize(const Runs: TStyledTextRuns): Double;
var
  Run: TStyledTextRun;
  Weights: array[0..96] of Integer;
  I, Id, Largest: Integer;
begin
  FillChar(Weights, SizeOf(Weights), 0);
  for Run in Runs do
    if not Run.LineBreak then Inc(Weights[EnsureRange(Round(Run.Size), 1, 96)], Length(Run.Text));
  Id := 11;
  Largest := 0;
  for I := 1 to High(Weights) do
    if Weights[I] > Largest then
    begin
      Largest := Weights[I];
      Id := I;
    end;
  Result := Id;
end;

function MarkdownText(const Value: string): string;
var
  C: Char;
begin
  Result := '';
  for C in Value do
  begin
    if C in ['\', '*', '_', '`', '[', ']', '|', '<', '>'] then Result := Result + '\';
    Result := Result + C;
  end;
end;

procedure WriteParagraphs(OutPart: TTextPart; const Runs: TStyledTextRuns; const Kind, Mode: string);
var
  First, Stop, I, Level: Integer;
  R: TStyledTextRun;
  Typical, MaxSize: Double;
  Style, Text, Element: RawByteString;
begin
  Typical := BodySize(Runs);
  First := 0;
  while First < Length(Runs) do
  begin
    Stop := First;
    MaxSize := 0;
    while (Stop < Length(Runs)) and not Runs[Stop].LineBreak do
    begin
      MaxSize := Max(MaxSize, Runs[Stop].Size);
      Inc(Stop);
    end;
    if Stop = First then
    begin
      Inc(First);
      Continue;
    end;
    Level := HeadingLevel(MaxSize, Typical);
    Element := 'p';
    if Level > 0 then Element := 'h' + IntToStr(Level);
    case Kind of
      'docx':
        begin
          OutPart.Add('<w:p>');
          if Level > 0 then OutPart.Add('<w:pPr><w:outlineLvl w:val="' + IntToStr(Level - 1) + '"/></w:pPr>');
        end;
      'html', 'htm': OutPart.Add('<' + Element + ' dir="auto">');
      'md', 'markdown': if Level > 0 then OutPart.Add(StringOfChar('#', Level) + ' ');
    end;
    for I := First to Stop - 1 do
    begin
      R := Runs[I];
      case Kind of
        'docx':
          begin
            Style := '';
            if R.Bold then Style := Style + '<w:b/>';
            if R.Italic then Style := Style + '<w:i/>';
            Style := Style + '<w:sz w:val="' + IntToStr(EnsureRange(Round(R.Size * 2), 2, 500)) + '"/>';
            OutPart.Add('<w:r><w:rPr>' + Style + '</w:rPr><w:t xml:space="preserve">' + Xml(R.Text) + '</w:t></w:r>');
          end;
        'html', 'htm':
          begin
            Text := Xml(R.Text);
            if (Mode = 'rich') then Text := '<span style="font-size:' + PdfNumber(R.Size) + 'pt">' + Text + '</span>';
            if R.Italic then Text := '<em>' + Text + '</em>';
            if R.Bold then Text := '<strong>' + Text + '</strong>';
            OutPart.Add(Text);
          end;
        'md', 'markdown':
          begin
            Text := MarkdownText(R.Text);
            if R.Italic then Text := '_' + Text + '_';
            if R.Bold then Text := '**' + Text + '**';
            OutPart.Add(Text);
          end;
      end;
    end;
    case Kind of
      'docx': OutPart.Add('</w:p>');
      'html', 'htm': OutPart.Add('</' + Element + '>'#10);
      'md', 'markdown': OutPart.Add(#10#10);
    end;
    First := Stop + 1;
  end;
end;

function WordSection(const Size: TPageSize): RawByteString;
var
  W, H: Integer;
begin
  W := EnsureRange(Round(Size.Width * 20), 144, 31680);
  H := EnsureRange(Round(Size.Height * 20), 144, 31680);
  Result := '<w:sectPr><w:pgSz w:w="' + IntToStr(W) + '" w:h="' + IntToStr(H) + '"/>' +
    '<w:pgMar w:top="540" w:right="540" w:bottom="540" w:left="540" w:header="270" w:footer="270" w:gutter="0"/></w:sectPr>';
end;

function WordPicture(const Name, Relation, W, H: string): RawByteString;
begin
  Result := '<w:p><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">' +
    '<wp:extent cx="' + W + '" cy="' + H + '"/><wp:docPr id="' + Name + '" name="Image ' + Name + '"/>' +
    '<a:graphic><a:graphicData uri="' + PictureNS + '"><pic:pic>' +
    '<pic:nvPicPr><pic:cNvPr id="0" name="Image ' + Name + '"/><pic:cNvPicPr/></pic:nvPicPr>' +
    '<pic:blipFill><a:blip r:embed="' + Relation + '"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>' +
    '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="' + W + '" cy="' + H + '"/></a:xfrm>' +
    '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>' +
    '</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>';
end;

function Presentation(Doc: TPdfDocument; Renderer: TPdfRenderClient): TBytes;
const
  Start = ' xmlns:p="' + SlideNS + '" xmlns:a="' + DrawingNS + '" xmlns:r="' + OfficeRel + '"';
  Tree = '<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>';
  Roles = '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2"' +
    ' accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>';
var
  Package: TDocumentPackage;
  Main, TypesList, Relations: TTextPart;
  Page, W, H: Integer;
  LabelText, S, RelId, Target, SlideW, SlideH, ImageW, ImageH, Left, Top, Description: string;
  First, Size: TPageSize;
  Scale, Factor: Double;
  Raster: TPixels;
begin
  Package := TDocumentPackage.Create;
  Main := TTextPart.Create;
  TypesList := TTextPart.Create;
  Relations := TTextPart.Create;
  try
    First := Doc.PageSize(1);
    Scale := Min(1.0, 2880.0 / Max(First.Width, First.Height));
    First.Width := Max(72.0, First.Width * Scale);
    First.Height := Max(72.0, First.Height * Scale);
    SlideW := DrawingSize(First.Width);
    SlideH := DrawingSize(First.Height);
    TypesList.Add(Declaration + TypesOpen + OverrideType('ppt/presentation.xml', 'presentationml.presentation.main') +
      OverrideType('ppt/slideMasters/master.xml', 'presentationml.slideMaster') +
      OverrideType('ppt/slideLayouts/layout.xml', 'presentationml.slideLayout'));
    Relations.Add(Declaration + RelOpen + Relationship('rMaster', 'slideMaster', 'slideMasters/master.xml'));
    Main.Add(Declaration + '<p:presentation' + Start + '>' +
      '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rMaster"/></p:sldMasterIdLst><p:sldIdLst>');
    for Page := 1 to Doc.PageCount do
    begin
      Size := Doc.PageSize(Page);
      Factor := Min(1.5, 1600.0 / Max(Size.Width, Size.Height));
      W := Max(1, Round(Size.Width * Factor));
      H := Max(1, Round(Size.Height * Factor));
      Raster := Renderer.Render(Doc.Bytes, Doc.Password, Page, W, H, 0, Rect(0, 0, W, H));
      S := IntToStr(Page);
      RelId := 'rSlide' + S;
      Target := 'slides/slide' + S + '.xml';
      Package.Add('ppt/media/page' + S + '.png', BytesString(EncodeRaster(Raster, 'png')));
      Raster.BGRA := nil;
      Package.Add('ppt/slides/_rels/slide' + S + '.xml.rels', Declaration + RelOpen +
        Relationship('rPicture', 'image', '../media/page' + S + '.png') +
        Relationship('rLayout', 'slideLayout', '../slideLayouts/layout.xml') + '</Relationships>');
      Relations.Add(Relationship(RelId, 'slide', Target));
      TypesList.Add(OverrideType('ppt/' + Target, 'presentationml.slide'));
      Main.Add('<p:sldId id="' + IntToStr(255 + Page) + '" r:id="' + RelId + '"/>');
      Scale := Min(First.Width / Size.Width, First.Height / Size.Height);
      ImageW := DrawingSize(Size.Width * Scale);
      ImageH := DrawingSize(Size.Height * Scale);
      Left := IntToStr(Max(Int64(0), Round((First.Width - Size.Width * Scale) * 6350)));
      Top := IntToStr(Max(Int64(0), Round((First.Height - Size.Height * Scale) * 6350)));
      LabelText := Xml(Doc.PageLabel(Page));
      Description := Xml(UTF8Encode(Copy(UTF8Decode(Trim(Doc.Text(Page))), 1, 252)));
      Package.Add('ppt/' + Target, Declaration + '<p:sld' + Start + '><p:cSld name="Page ' + LabelText + '">' + Tree +
        '<p:pic><p:nvPicPr><p:cNvPr id="2" name="Page ' + LabelText + '" descr="' + Description +
        '"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed="rPicture"/>' +
        '<a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x="' + Left + '" y="' + Top +
        '"/><a:ext cx="' + ImageW + '" cy="' + ImageH + '"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/>' +
        '</a:prstGeom></p:spPr></p:pic></p:spTree></p:cSld></p:sld>');
    end;
    Main.Add('</p:sldIdLst><p:sldSz cx="' + SlideW + '" cy="' + SlideH +
      '"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>');
    Package.Add('ppt/presentation.xml', Main.Content);
    Package.Add('_rels/.rels', Declaration + RelOpen + Relationship('rOffice', 'officeDocument', 'ppt/presentation.xml') + '</Relationships>');
    Relations.Add('</Relationships>');
    Package.Add('ppt/_rels/presentation.xml.rels', Relations.Content);
    TypesList.Add('</Types>');
    Package.Add('[Content_Types].xml', TypesList.Content);
    Package.Add('ppt/slideMasters/master.xml', Declaration + '<p:sldMaster' + Start + '><p:cSld>' + Tree +
      '</p:spTree></p:cSld>' + Roles + '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rLayout"/>' +
      '</p:sldLayoutIdLst></p:sldMaster>');
    Package.Add('ppt/slideLayouts/layout.xml', Declaration + '<p:sldLayout' + Start + ' type="blank"><p:cSld name="Blank">' +
      Tree + '</p:spTree></p:cSld></p:sldLayout>');
    Package.Add('ppt/slideMasters/_rels/master.xml.rels', Declaration + RelOpen +
      Relationship('rLayout', 'slideLayout', '../slideLayouts/layout.xml') + '</Relationships>');
    Package.Add('ppt/slideLayouts/_rels/layout.xml.rels', Declaration + RelOpen +
      Relationship('rMaster', 'slideMaster', '../slideMasters/master.xml') + '</Relationships>');
    Result := Package.Finish;
  finally
    Relations.Free;
    TypesList.Free;
    Main.Free;
    Package.Free;
  end;
end;

function ExportOffice(Doc: TPdfDocument; Renderer: TPdfRenderClient; const Kind, HtmlMode: string;
  out Warnings: TStringArray; Cancelled: TRenderCancelled): TBytes;
var
  Package: TDocumentPackage;
  OutPart, Relations: TTextPart;
  Page, PictureCount, N: Integer;
  Size: TPageSize;
  Art: TArtwork;
  Dimensions: TPixels;
  Image: TBytes;
  Number, Name, W, H, Wrapping: string;
  ImageW, ImageH, Ratio: Double;
  HasDocx, HasHtml, Clipped: Boolean;
begin
  Doc.Require(pcCopy);
  Warnings := nil;
  HasDocx := Kind = 'docx';
  HasHtml := (Kind = 'html') or (Kind = 'htm');
  if not HasDocx and not HasHtml and (Kind <> 'rtf') and (Kind <> 'pptx') and (Kind <> 'md') and (Kind <> 'markdown') then
    raise EPdf.Create('Choose a .docx, .pptx, .html, .rtf, or .md file');
  if (HtmlMode <> 'simple') and (HtmlMode <> 'rich') then raise EPdf.Create('Choose rich or simple HTML');
  if (Doc.PageCount < 1) or (Doc.PageCount > MaxExportPages) then raise EPdf.Create('Export up to 1000 pages at a time');
  if Kind = 'rtf' then
  begin
    Warnings := TStringArray.Create('RTF export contains the document text.');
    Exit(ExportDocumentText(Doc, AllPages(Doc.PageCount), 'rtf'));
  end;
  if Kind = 'pptx' then
  begin
    if Renderer = nil then raise EPdf.Create('A renderer is required for slide images');
    Warnings := TStringArray.Create('Each slide contains a page image.');
    Exit(Presentation(Doc, Renderer));
  end;
  Package := nil;
  Relations := nil;
  OutPart := TTextPart.Create;
  PictureCount := 0;
  try
    if HasDocx then
    begin
      Package := TDocumentPackage.Create;
      Relations := TTextPart.Create;
      Relations.Add(Declaration + RelOpen);
      OutPart.Add(Declaration + '<w:document xmlns:w="' + WordNS + '" xmlns:r="' + OfficeRel + '" xmlns:wp="' +
        WordDrawingNS + '" xmlns:a="' + DrawingNS + '" xmlns:pic="' + PictureNS + '"><w:body>');
    end
    else if HasHtml then
    begin
      OutPart.Add('<!doctype html><html><head><meta charset="utf-8"><title>' + Xml(Doc.Metadata('Title')) + '</title>');
      if HtmlMode = 'rich' then OutPart.Add('<style>body{margin:2rem;font-family:system-ui,sans-serif} ' +
        'section{margin:0 auto 2rem;max-width:100%}p{margin:.2em 0;white-space:pre-wrap}img{max-width:100%;height:auto}</style>');
      OutPart.Add('</head><body>'#10);
    end;
    for Page := 1 to Doc.PageCount do
    begin
      if Assigned(Cancelled) and Cancelled() then raise EPdf.Create('Document export cancelled');
      Size := Doc.PageSize(Page);
      if HasHtml then
      begin
        Wrapping := '';
        if HtmlMode = 'rich' then Wrapping := ' style="width:' + PdfNumber(Size.Width) + 'pt"';
        OutPart.Add('<section' + Wrapping + ' aria-label="Page ' + Xml(Doc.PageLabel(Page)) + '">'#10);
      end;
      if (Page > 1) and not HasHtml and not HasDocx then OutPart.Add('---'#10#10);
      WriteParagraphs(OutPart, Doc.StyledText(Page), Kind, HtmlMode);
      if HasHtml or HasDocx then
      begin
        N := 0;
        Clipped := False;
        for Art in Doc.Artwork(Page) do
        begin
          if Assigned(Cancelled) and Cancelled() then raise EPdf.Create('Document export cancelled');
          if Art.IsForm then
          begin
            Clipped := True;
            Continue;
          end;
          if (Art.PixelWidth = 0) or (Art.PixelHeight = 0) or (Int64(Art.PixelWidth) * Art.PixelHeight > 16000000) or
            (N >= 64) or (PictureCount >= 4000) then
          begin
            Clipped := True;
            Continue;
          end;
          try
            Dimensions := Doc.ArtworkPixels(Page, Art.Number);
            Image := EncodeRaster(Dimensions, 'png', True);
          except
            on E: EPdf do
            begin
              Clipped := True;
              Continue;
            end;
          end;
          Inc(N);
          Inc(PictureCount);
          ImageW := Max(1.0, Art.Bounds.Right - Art.Bounds.Left);
          ImageH := Max(1.0, Art.Bounds.Top - Art.Bounds.Bottom);
          Ratio := Min(1.0, Min(Max(72.0, Size.Width - 54) / ImageW, Max(72.0, Size.Height - 72) / ImageH));
          Number := IntToStr(PictureCount);
          if HasDocx then
          begin
            Name := 'media/image' + Number + '.png';
            Package.Add('word/' + Name, BytesString(Image));
            Relations.Add(Relationship('img' + Number, 'image', Name));
            W := DrawingSize(ImageW * Ratio);
            H := DrawingSize(ImageH * Ratio);
            OutPart.Add(WordPicture(Number, 'img' + Number, W, H));
          end
          else
            OutPart.Add('<img alt="Image from page ' + Xml(Doc.PageLabel(Page)) + '" width="' +
              IntToStr(EnsureRange(Round(ImageW * Ratio * 4.0 / 3), 1, 4096)) +
              '" src="data:image/png;base64,' + EncodeStringBase64(BytesString(Image)) + '">'#10);
          Image := nil;
          Dimensions.BGRA := nil;
        end;
        if Clipped then
        begin
          SetLength(Warnings, Length(Warnings) + 1);
          Warnings[High(Warnings)] := Format('Some figures on page %d could not be exported as separate images.', [Page]);
        end;
      end;
      if HasHtml then OutPart.Add('</section>'#10);
      if HasDocx then
      begin
        if Page < Doc.PageCount then OutPart.Add('<w:p><w:pPr>' + WordSection(Size) + '</w:pPr></w:p>')
        else OutPart.Add(WordSection(Size));
      end;
    end;
    if HasDocx then
    begin
      OutPart.Add('</w:body></w:document>');
      Package.Add('word/document.xml', OutPart.Content);
      Relations.Add('</Relationships>');
      Package.Add('word/_rels/document.xml.rels', Relations.Content);
      Package.Add('_rels/.rels', Declaration + RelOpen + Relationship('rOffice', 'officeDocument', 'word/document.xml') + '</Relationships>');
      Package.Add('[Content_Types].xml', Declaration + TypesOpen +
        OverrideType('word/document.xml', 'wordprocessingml.document.main') + '</Types>');
      Result := Package.Finish;
    end
    else
    begin
      if HasHtml then OutPart.Add('</body></html>');
      Result := StringBytes(OutPart.Content);
    end;
  finally
    OutPart.Free;
    Relations.Free;
    Package.Free;
  end;
end;

end.
