unit pccommands;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, fpjson, pcbase, pcdocument, pcsession, pcocr, pcrenderpipe, pcocrreview;

type
  TToolSpec = record
    Name, Title, Description, Arguments: string;
    ReadOnly, Compact: Boolean;
  end;

  TOcrBatchStopRequested = function(FileIndex, FileCount: Integer): Boolean of object;

  TPdfCommands = class
  private
    FWorkspace: TPdfWorkspace;
    FRenderer: TPdfRenderClient;
    FCancelled: TRenderCancelled;
    FWaitForSaveValidation: TValidationWait;
    FOcrBatchStopRequested: TOcrBatchStopRequested;
    FOcrReviews: TOcrReviewStore;
    FBaseRoot, FReadRoot, FWriteRoot: string;
    FFillDateFormat, FFillDateLanguage: string;
    function ResolvePath(const Path: string; Writing, Directory: Boolean;
      out Lease, BaseLease: TPathLease): string;
    function OpenDetached(const Path, Password: string): TPdfDocument;
    function OpenDocument(const Path, Password: string): TPdfSession;
    function Document(Args: TJSONObject): TPdfSession;
    procedure SaveDocument(Session: TPdfSession; const Path: string; Full: Boolean = False;
      FlattenFillSign: Boolean = False);
    procedure RenameDocument(Session: TPdfSession; const NewName: string);
    procedure ReloadDocument(Session: TPdfSession; Discard: Boolean; const Password: string);
    procedure SaveData(const Path: string; const Data: TBytes; Overwrite: Boolean = True);
    function RunInternal(const Tool: string; Args: TJSONObject): TJSONData;
    function Organize(const Tool: string; Args: TJSONObject): TJSONData;
    function View(const Tool: string; Args: TJSONObject): TJSONData;
    function Review(const Tool: string; Args: TJSONObject): TJSONData;
    function Redact(const Tool: string; Args: TJSONObject): TJSONData;
    function Ocr(const Tool: string; Args: TJSONObject): TJSONData;
    function OcrWords(Args: TJSONObject): TJSONData;
    function ApplyOcrReview(Args: TJSONObject): TJSONData;
    function EnhanceScan(Args: TJSONObject): TJSONData;
    function EnhanceCamera(Args: TJSONObject): TJSONData;
    function Content(const Tool: string; Args: TJSONObject): TJSONData;
    function Artwork(const Tool: string; Args: TJSONObject): TJSONData;
    function Structure(const Tool: string; Args: TJSONObject): TJSONData;
    function Printing(const Tool: string; Args: TJSONObject): TJSONData;
    function FillSign(const Tool: string; Args: TJSONObject): TJSONData;
  public
    constructor Create(Workspace: TPdfWorkspace; const BaseRoot: string = '';
      const ReadRoot: string = ''; const WriteRoot: string = '');
    destructor Destroy; override;
    function Execute(const Tool: string; Args: TJSONObject): TJSONData;
    procedure CommitOcr(Session: TPdfSession; const Pages: TOcrPages);
    procedure ExportEditableOcr(Session: TPdfSession; const Pages: TOcrPages; const Destination: string);
    property Workspace: TPdfWorkspace read FWorkspace;
    property Cancelled: TRenderCancelled read FCancelled write FCancelled;
    property WaitForSaveValidation: TValidationWait read FWaitForSaveValidation write FWaitForSaveValidation;
    // Use zero-based file indices. Once a file starts, it is recognized and saved as a unit.
    property OcrBatchStopRequested: TOcrBatchStopRequested
      read FOcrBatchStopRequested write FOcrBatchStopRequested;
  end;

function ToolList(Compact: Boolean; const Query: string = ''): TJSONArray;
function SessionSummary(Session: TPdfSession): TJSONObject;
function JsonRect(const Box: TPdfRect): TJSONArray;
function ParseJson(const Data: RawByteString): TJSONData;
function JobPages(Data: TJSONData; Count: Integer): TIntArray;

implementation

uses Math, Types, StrUtils, JSONParser, JSONScanner, Base64, pcpages, pcedits, pccontent, pcraster,
  pcstructure, pcprinting, pcsign, pcforms, pcrevisions, pcgeometry, pcartwork, pcformdata,
  pcredact, pcinitialview, pcoffice, pcfieldedit, pcqpdf, pcqpdfapi, pcannotdata, pcxfa, pcsource,
  pcredactsearch, pcfillmarks, pcscanclean, pcdecorative, pcformtags, pcmpedittext, pccamera,
  pcpagelabels, pcsignaturephoto;

const
  ToolSpecs: array[0..39] of TToolSpec = (
    (Name:'doc_open'; Title:'Open PDF'; Description:'Open a PDF in the current workspace.';
      Arguments:'path:s! password:s'; ReadOnly:False; Compact:True),
    (Name:'doc_create'; Title:'Create PDF'; Description:'Create a blank PDF or convert a text, image, or Office file.';
      Arguments:'from:s width:n height:n text:s path:s dpi:i'; ReadOnly:False; Compact:True),
    (Name:'doc_list'; Title:'Open documents'; Description:'List open documents and their saved state.';
      Arguments:''; ReadOnly:True; Compact:True),
    (Name:'doc_info'; Title:'Document properties'; Description:'Inspect PDF metadata, structure, fonts and permissions.';
      Arguments:'doc:i fonts:b'; ReadOnly:True; Compact:True),
    (Name:'doc_save'; Title:'Save PDF'; Description:'Verify and atomically save the active document, optionally locking Fill & Sign items into the pages.';
      Arguments:'doc:i path:s full:b flatten_fill_sign:b'; ReadOnly:False; Compact:True),
    (Name:'doc_close'; Title:'Close PDF'; Description:'Close a PDF after checking for unsaved changes.';
      Arguments:'doc:i discard_changes:b'; ReadOnly:False; Compact:True),
    (Name:'doc_undo'; Title:'Undo edit'; Description:'Restore the previous revision of the PDF.';
      Arguments:'doc:i'; ReadOnly:False; Compact:True),
    (Name:'doc_redo'; Title:'Redo edit'; Description:'Reapply the next revision of the PDF.';
      Arguments:'doc:i'; ReadOnly:False; Compact:True),
    (Name:'edit_undo'; Title:'Undo edit'; Description:'Restore the previous revision of the specified PDF.';
      Arguments:'doc:i!'; ReadOnly:False; Compact:True),
    (Name:'edit_redo'; Title:'Redo edit'; Description:'Reapply the next revision of the specified PDF.';
      Arguments:'doc:i!'; ReadOnly:False; Compact:True),
    (Name:'doc_unlock'; Title:'Unlock owner permissions'; Description:'Open the current PDF using the owner password.';
      Arguments:'doc:i password:s!'; ReadOnly:False; Compact:False),
    (Name:'doc_set_metadata'; Title:'Edit document properties'; Description:'Update PDF Info and optional initial view settings together.';
      Arguments:'doc:i title:s author:s subject:s keywords:s creator:s producer:s initial_view:o'; ReadOnly:False; Compact:False),
    (Name:'doc_protect'; Title:'Protect with passwords'; Description:'Apply AES-256 encryption and PDF author permissions.';
      Arguments:'doc:i user_password:s owner_password:s! copy:b assemble:b modify:b comments:b forms:b print:b high_resolution_print:b';
      ReadOnly:False; Compact:False),
    (Name:'doc_unprotect'; Title:'Remove PDF protection'; Description:'Remove encryption using owner permissions.';
      Arguments:'doc:i'; ReadOnly:False; Compact:False),
    (Name:'page_render'; Title:'Render page to PNG'; Description:'Export a page or return a base64 PNG. Pages start at 1.';
      Arguments:'doc:i page:i dpi:n rotation:i out:s format:s'; ReadOnly:True; Compact:True),
    (Name:'page_labels'; Title:'Page labels'; Description:'List logical page labels.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'page_set_label'; Title:'Set a page label'; Description:'Set the label of one page, preserving other labels.';
      Arguments:'doc:i page:i! label:s!'; ReadOnly:False; Compact:False),
    (Name:'page_number'; Title:'Number pages';
      Description:'Label a range of pages using decimal, Roman, alphabetic or prefix-only numbering. Later pages keep their labels. Undoable.';
      Arguments:'doc:i! from:i! to:i! style:s prefix:s start:i'; ReadOnly:False; Compact:False),
    (Name:'text_extract'; Title:'Extract text'; Description:'Extract text and logical page labels for the requested pages.';
      Arguments:'doc:i page:i pages:p'; ReadOnly:True; Compact:True),
    (Name:'text_find'; Title:'Find text'; Description:'Search pages for text and return match coordinates in PDF points.';
      Arguments:'doc:i query:s! pages:p limit:i case_sensitive:b whole_word:b'; ReadOnly:True; Compact:True),
    (Name:'text_word_count'; Title:'Count words'; Description:'Count words and Unicode characters in the extracted text.';
      Arguments:'doc:i pages:p'; ReadOnly:True; Compact:False),
    (Name:'bookmark_list'; Title:'Bookmarks'; Description:'List the nested bookmark tree with navigation targets.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'page_rotate'; Title:'Rotate pages'; Description:'Rotate selected pages clockwise by a multiple of 90 degrees.';
      Arguments:'doc:i pages:p degrees:i! subset:s orientation:s'; ReadOnly:False; Compact:True),
    (Name:'page_delete'; Title:'Delete pages'; Description:'Remove selected pages from the PDF.';
      Arguments:'doc:i pages:p!'; ReadOnly:False; Compact:True),
    (Name:'page_reorder'; Title:'Reorder pages'; Description:'Set a new page order using every page exactly once.';
      Arguments:'doc:i pages:p!'; ReadOnly:False; Compact:False),
    (Name:'page_insert_blank'; Title:'Insert blank page'; Description:'Insert a blank page of the specified size.';
      Arguments:'doc:i before:i at:i width:n height:n'; ReadOnly:False; Compact:False),
    (Name:'page_insert_file'; Title:'Insert pages from PDF'; Description:'Insert pages from a PDF, retaining associated features.';
      Arguments:'doc:i before:i at:i path:s! pages:p password:s'; ReadOnly:False; Compact:False),
    (Name:'doc_combine'; Title:'Combine files'; Description:'Combine an ordered list of paths or open document numbers and preserve source bookmarks.';
      Arguments:'paths:a! passwords:a pages:a out:s'; ReadOnly:False; Compact:False),
    (Name:'page_extract'; Title:'Extract pages'; Description:'Copy selected pages to a new document.';
      Arguments:'doc:i pages:p! out:s separate:b out_dir:s delete:b'; ReadOnly:False; Compact:False),
    (Name:'doc_split'; Title:'Split document'; Description:'Split the PDF at regular intervals or before specified pages.';
      Arguments:'doc:i every:i before:p breaks:p bookmarks:b max_mb:n out_dir:s!'; ReadOnly:False; Compact:False),
    (Name:'layer_list'; Title:'Layers'; Description:'List optional-content groups and their default visibility.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'layer_set'; Title:'Change layer visibility'; Description:'Show or hide an optional-content group by its one-based index.';
      Arguments:'doc:i index:i! visible:b!'; ReadOnly:False; Compact:False),
    (Name:'attachment_list'; Title:'Attachments'; Description:'List filenames of document attachments.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'attachment_save'; Title:'Save attachment'; Description:'Save an attachment to a user-selected output path.';
      Arguments:'doc:i index:i! out:s!'; ReadOnly:False; Compact:False),
    (Name:'form_fields'; Title:'Form fields'; Description:'List form widgets, values, types, and available choices.';
      Arguments:'doc:i page:i'; ReadOnly:True; Compact:False),
    (Name:'form_fill'; Title:'Fill form fields'; Description:'Set a map of named text, checkbox, radio, and choice values in one edit.';
      Arguments:'doc:i values:o field:s value:s'; ReadOnly:False; Compact:False),
    (Name:'form_clear'; Title:'Clear form'; Description:'Reset editable fields to their document-defined default values.';
      Arguments:'doc:i'; ReadOnly:False; Compact:False),
    (Name:'form_reset'; Title:'Reset form fields'; Description:'Restore all fields or selected named fields to their defaults. Undoable.';
      Arguments:'doc:i! fields:a'; ReadOnly:False; Compact:False),
    (Name:'comment_list'; Title:'Comments'; Description:'List markup, replies, and review states. Filter by text, author, type, or status.';
      Arguments:'doc:i page:i all:b include_history:b query:s author:s type:s status:s marked:b'; ReadOnly:True; Compact:False),
    (Name:'comment_add'; Title:'Add comment'; Description:'Add markup or a reply. rect and points use PDF user space. strokes uses displayed page points from the top left for ink or freehand_highlight.';
      Arguments:'doc:i page:i type:s contents:s author:s reply_to:s rect:a quads:a find:s points:a strokes:a color:s opacity:n stroke:n width:n';
      ReadOnly:False; Compact:False)
  );
  ReviewSpecs: array[0..8] of TToolSpec = (
    (Name:'comment_edit'; Title:'Edit comment'; Description:'Change the text of a comment.';
      Arguments:'doc:i page:i id:s! contents:s!'; ReadOnly:False; Compact:False),
    (Name:'comment_delete'; Title:'Delete comment'; Description:'Remove a comment and its replies.';
      Arguments:'doc:i page:i id:s!'; ReadOnly:False; Compact:False),
    (Name:'comment_set_status'; Title:'Set comment status'; Description:'Record a hidden review reply by the selected reviewer.';
      Arguments:'doc:i page:i id:s! status:s! author:s'; ReadOnly:False; Compact:False),
    (Name:'comment_mark'; Title:'Mark or unmark a comment'; Description:'Record a comment checkmark in review history.';
      Arguments:'doc:i page:i id:s! marked:b! author:s'; ReadOnly:False; Compact:False),
    (Name:'comment_lock'; Title:'Lock or unlock a comment'; Description:'Set the comment’s deletion and geometry lock.';
      Arguments:'doc:i page:i id:s! locked:b!'; ReadOnly:False; Compact:False),
    (Name:'redact_mark'; Title:'Mark for redaction';
      Description:'Mark a rectangle, whole pages, literal text or a pattern. Use an ICU regular expression with regex.';
      Arguments:'doc:i page:i pages:p rect:a find:s words:a pattern:s regex:s validate:s whole_pages:b ' +
        'case_sensitive:b whole_words:b fill:s author:s';
      ReadOnly:False; Compact:False),
    (Name:'redact_list'; Title:'Redaction marks'; Description:'List marked areas in displayed page coordinates.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'redact_clear'; Title:'Remove redaction marks'; Description:'Remove redaction marks before applying them.';
      Arguments:'doc:i'; ReadOnly:False; Compact:False),
    (Name:'redact_apply'; Title:'Apply redactions';
      Description:'Write a new redacted PDF. Set raster:false with a new path to remove marked PDF content and preserve unmarked text. Set raster:true to rebuild the PDF from covered page pixels.';
      Arguments:'doc:i path:s pages:p raster:b! dpi:i'; ReadOnly:False; Compact:False)
  );
  OcrSpecs: array[0..6] of TToolSpec = (
    (Name:'ocr_languages'; Title:'OCR languages'; Description:'List installed recognition language models.';
      Arguments:''; ReadOnly:True; Compact:False),
    (Name:'ocr_recognize'; Title:'Recognize text'; Description:'Recognize scans, add a searchable text layer, or write a separate editable PDF.';
      Arguments:'doc:i pages:p language:s dpi:i auto_rotate:b deskew:b denoise:b binarize:b allow_existing_text:b skip_text_pages:b force_ocr:b verify_only:b output:s out:s dictionary:a';
      ReadOnly:False; Compact:False),
    (Name:'ocr_recognize_files'; Title:'Recognize a folder of PDFs';
      Description:'Write searchable copies of PDFs in a selected folder, optionally skipping whole files that contain text.';
      Arguments:'folder:s! out_dir:s! language:s dpi:i auto_rotate:b deskew:b denoise:b binarize:b allow_existing_text:b skip_text_pages:b skip_text_files:b force_ocr:b';
      ReadOnly:False; Compact:False),
    (Name:'ocr_words'; Title:'Review recognized words';
      Description:'Return words, confidence, and boxes in display points. retain_review keeps the words and document revision for ocr_review_apply.';
      Arguments:'doc:i! pages:p language:s dpi:n engine:s strategy:s region:a auto_rotate:b deskew:b denoise:b binarize:b retain_review:b skip_text_pages:b force_ocr:b';
      ReadOnly:True; Compact:False),
    (Name:'ocr_review_apply'; Title:'Accept or discard an OCR review';
      Description:'Correct retained words by one-based page and word position. Apply searchable text, write a separate editable PDF, or discard the review.';
      Arguments:'doc:i! review:i! corrections:a output_mode:s out:s discard:b'; ReadOnly:False; Compact:False),
    (Name:'page_enhance_scan'; Title:'Enhance scanned file';
      Description:'Clean the scanned images on selected pages in place while preserving recognized text, comments and links.';
      Arguments:'doc:i pages:p level:i edge_shadows:b despeckle:b'; ReadOnly:False; Compact:False),
    (Name:'page_enhance_camera'; Title:'Enhance camera image';
      Description:'Straighten a photographed page using eight corner coordinates in displayed page points, or detect the edges automatically. Changes can be undone.';
      Arguments:'doc:i page:i corners:a mode:s level:i'; ReadOnly:False; Compact:False)
  );
  ContentSpecs: array[0..23] of TToolSpec = (
    (Name:'content_list'; Title:'Page text objects'; Description:'List editable PDF text objects or aligned paragraphs on a page.';
      Arguments:'doc:i page:i paragraph:b'; ReadOnly:True; Compact:False),
    (Name:'text_edit'; Title:'Replace existing text';
      Description:'Replace a text object or an aligned paragraph using its original font.';
      Arguments:'doc:i page:i object:i! text:s! paragraph:b generation:i'; ReadOnly:False; Compact:False),
    (Name:'text_replace'; Title:'Find and replace text';
      Description:'Replace the first or all matches in editable page text using its original font. Reports matches skipped. Undoable.';
      Arguments:'doc:i find:s! replace:s! pages:p case_sensitive:b whole_words:b all:b'; ReadOnly:False; Compact:False),
    (Name:'page_add_text'; Title:'Add page text';
      Description:'Add editable text using a standard PDF font and PDF user-space coordinates.';
      Arguments:'doc:i page:i x:n! y:n! text:s! size:n font:s color:s'; ReadOnly:False; Compact:False),
    (Name:'page_add_image'; Title:'Place an image';
      Description:'Place a PNG, JPEG, TIFF, or BMP image on a PDF page.';
      Arguments:'doc:i page:i path:s! rect:a!'; ReadOnly:False; Compact:False),
    (Name:'page_images'; Title:'Page images and artwork';
      Description:'List images and grouped artwork with bounds in displayed page points.';
      Arguments:'doc:i page:i'; ReadOnly:True; Compact:False),
    (Name:'image_hit'; Title:'Find artwork at a point';
      Description:'List artwork whose visible bounding rectangle contains a point on the displayed page.';
      Arguments:'doc:i page:i point:a!'; ReadOnly:True; Compact:False),
    (Name:'image_edit'; Title:'Edit selected artwork';
      Description:'Move, transform, replace, crop, remove a crop, ungroup, delete, or reorder artwork. Coordinates start at the displayed top left.';
      Arguments:'doc:i page:i image:i! action:s! rect:a matrix:a quarters:i degrees:n path:s generation:i';
      ReadOnly:False; Compact:False),
    (Name:'image_save'; Title:'Save a page image';
      Description:'Save one raster image with transparency as PNG or copy the original JPEG.';
      Arguments:'doc:i page:i image:i! path:s!'; ReadOnly:False; Compact:False),
    (Name:'page_add_link'; Title:'Create a link'; Description:'Add a link to a PDF page or an HTTP(S) URL.';
      Arguments:'doc:i page:i rect:a! to_page:i url:s'; ReadOnly:False; Compact:False),
    (Name:'page_crop'; Title:'Crop pages'; Description:'Set or reset the page crop box.';
      Arguments:'doc:i pages:p rect:a reset:b'; ReadOnly:False; Compact:False),
    (Name:'page_flatten_annotations'; Title:'Flatten annotations';
      Description:'Flatten visible page annotations and widgets into the PDF page content.';
      Arguments:'doc:i pages:p for_print:b'; ReadOnly:False; Compact:False),
    (Name:'doc_decorate'; Title:'Page decorations';
      Description:'Add, update, or remove a header, footer, watermark, background, or Bates numbering.';
      Arguments:'doc:i pages:p kind:s! text:s color:s size:n opacity:n angle:n start:i digits:i remove:b';
      ReadOnly:False; Compact:False),
    (Name:'doc_reduce'; Title:'Reduce PDF file size';
      Description:'Use lossless structural compression and report the before and after sizes.';
      Arguments:'doc:i out:s'; ReadOnly:False; Compact:False),
    (Name:'doc_export_text'; Title:'Export text document'; Description:'Export text to UTF-8 text, HTML, or RTF.';
      Arguments:'doc:i pages:p format:s out:s!'; ReadOnly:True; Compact:False),
    (Name:'doc_export_office'; Title:'Export to document or presentation';
      Description:'Export editable DOCX, HTML, Markdown or RTF, or page images on PPTX slides.';
      Arguments:'doc:i path:s! html_mode:s'; ReadOnly:False; Compact:False),
    (Name:'fill_sign_add'; Title:'Place Fill & Sign item';
      Description:'Place text, a date, a check, cross, dot or line, or typed, drawn, image or scanned signatures and initials. Position is in points from the displayed top left.';
      Arguments:'doc:i page:i type:s! at:a! text:s path:s scan:b sensitivity:i image_data:s strokes:a font_size:n color:s border:n border_color:s border_shape:s author:s format:s language:s';
      ReadOnly:False; Compact:False),
    (Name:'fill_sign_list'; Title:'List Fill & Sign items'; Description:'Read visible items on a page and their displayed rectangles.';
      Arguments:'doc:i page:i'; ReadOnly:True; Compact:False),
    (Name:'fill_sign_move'; Title:'Move or resize a Fill & Sign item'; Description:'Set the displayed rectangle of a placed item.';
      Arguments:'doc:i page:i id:s! rect:a!'; ReadOnly:False; Compact:False),
    (Name:'fill_sign_flatten'; Title:'Lock Fill & Sign items'; Description:'Bake visible Fill & Sign marks into pages while retaining other comments and form fields.';
      Arguments:'doc:i pages:p'; ReadOnly:False; Compact:False),
    (Name:'fill_sign_date_format'; Title:'Set Fill & Sign date format'; Description:'Read or set the date pattern and language for this automation session.';
      Arguments:'format:s language:s'; ReadOnly:False; Compact:False),
    (Name:'fill_sign_edit'; Title:'Edit Fill & Sign text'; Description:'Regenerate the appearance of a text or date item while retaining its identity and top-left position.';
      Arguments:'doc:i page:i id:s! text:s font_size:n color:s border:n border_color:s border_shape:s'; ReadOnly:False; Compact:False),
    (Name:'fill_sign_delete'; Title:'Delete Fill & Sign item'; Description:'Remove an unlocked Fill & Sign item. Undoable.';
      Arguments:'doc:i page:i id:s!'; ReadOnly:False; Compact:False),
    (Name:'fill_sign_lock'; Title:'Lock or unlock Fill & Sign item'; Description:'Protect or release an item without flattening its appearance.';
      Arguments:'doc:i page:i id:s! locked:b!'; ReadOnly:False; Compact:False)
  );
  StructureSpecs: array[0..27] of TToolSpec = (
    (Name:'bookmark_add'; Title:'Add bookmark'; Description:'Create a bookmark targeting a page, optionally under a parent.';
      Arguments:'doc:i page:i! title:s! parent:i'; ReadOnly:False; Compact:False),
    (Name:'bookmark_edit'; Title:'Edit bookmark'; Description:'Change the title or destination of a bookmark.';
      Arguments:'doc:i index:i! page:i title:s'; ReadOnly:False; Compact:False),
    (Name:'bookmark_delete'; Title:'Delete bookmark'; Description:'Delete the selected bookmark and its children.';
      Arguments:'doc:i index:i!'; ReadOnly:False; Compact:False),
    (Name:'attachment_add'; Title:'Embed attachment'; Description:'Embed a file in the document.';
      Arguments:'doc:i path:s! name:s description:s'; ReadOnly:False; Compact:False),
    (Name:'attachment_delete'; Title:'Remove attachment'; Description:'Remove an embedded file by name.';
      Arguments:'doc:i name:s!'; ReadOnly:False; Compact:False),
    (Name:'doc_set_language'; Title:'Document language'; Description:'Set a BCP 47 default language tag.';
      Arguments:'doc:i language:s!'; ReadOnly:False; Compact:False),
    (Name:'doc_initial_view'; Title:'Document initial view'; Description:'Read or set PDF opening navigation, layout, magnification, page, and window preferences.';
      Arguments:'doc:i navigation:s layout:s magnification:u page:i fit_window:b center_window:b full_screen:b '+
        'display_title:b hide_menubar:b hide_toolbar:b hide_window_ui:b language:s binding:s';
      ReadOnly:False; Compact:False),
    (Name:'accessibility_check'; Title:'Check accessibility properties';
      Description:'Check title, language, tags, bookmark names, figure alternate text and tab order.';
      Arguments:'doc:i out:s'; ReadOnly:True; Compact:False),
    (Name:'accessibility_fix'; Title:'Fix an accessibility problem';
      Description:'Set the primary language, use the document title in the title bar, or set all pages to structure tab order. Undoable.';
      Arguments:'doc:i rule:s! value:s'; ReadOnly:False; Compact:False),
    (Name:'accessibility_autotag_form_fields'; Title:'Tag form fields';
      Description:'Add structure tags for untagged AcroForm widgets. Undoable.';
      Arguments:'doc:i'; ReadOnly:False; Compact:False),
    (Name:'accessibility_figures'; Title:'List tagged figures';
      Description:'List reachable tagged figures in document order with object numbers, alternate text and page locations.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'accessibility_set_alt'; Title:'Set alternate text';
      Description:'Set or clear a tagged figure’s alternate text. Mark page artwork as decorative with decorative=true.';
      Arguments:'doc:i figure:i! alt:s decorative:b'; ReadOnly:False; Compact:False),
    (Name:'doc_sanitize'; Title:'Remove metadata and actions';
      Description:'Remove selected metadata, embedded files, and JavaScript or launch actions in a full rewrite.';
      Arguments:'doc:i metadata:b attachments:b actions:b'; ReadOnly:False; Compact:False),
    (Name:'doc_compare'; Title:'Compare PDFs'; Description:'Compare words or appearance, optionally reporting only selected pages of the newer PDF.';
      Arguments:'doc:i path:s! password:s text:b visual:b pages:p limit:i out:s'; ReadOnly:True; Compact:False),
    (Name:'doc_print'; Title:'Print document'; Description:'Send pages to a Windows printer or save the imposed sheets as a PDF with out.';
      Arguments:'doc:i pages:p printer:s copies:i collate:b scaling:s scale:n mode:s grayscale:b marks:b reverse:b odd:b even:b ' +
        'cols:i rows:i booklet_side:s binding:s border:b paper:s orientation:s margin:n area:a dpi:i out:s as_image:b';
      ReadOnly:False; Compact:False),
    (Name:'doc_print_preview'; Title:'Preview a print sheet'; Description:'Render an imposed sheet to PNG with its page placements.';
      Arguments:'doc:i pages:p scaling:s scale:n mode:s grayscale:b marks:b reverse:b odd:b even:b ' +
        'cols:i rows:i booklet_side:s binding:s border:b paper:s orientation:s margin:n area:a dpi:i sheet:i out:s';
      ReadOnly:False; Compact:False),
    (Name:'sign_validate'; Title:'Verify digital signatures';
      Description:'Verify detached CMS signatures and report Windows local trust and signed revision coverage.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'sign_document'; Title:'Sign with a certificate';
      Description:'Append a detached SHA-256 signature using a PKCS #12 file or a Windows digital ID.';
      Arguments:'doc:i path:s id:s password:s reason:s page:i field:s rect:a out:s';
      ReadOnly:False; Compact:False),
    (Name:'sign_windows_ids'; Title:'Windows signing identities';
      Description:'List certificates in the current user’s Personal store and availability of signing keys.';
      Arguments:''; ReadOnly:True; Compact:False),
    (Name:'form_create'; Title:'Create form field';
      Description:'Create a text, checkbox, radio, list, combo, reset button, or signature widget.';
      Arguments:'doc:i page:i name:s! type:s! rect:a! value:s label:s options:a required:b read_only:b multiline:b editable:b multi_select:b';
      ReadOnly:False; Compact:False),
    (Name:'form_properties'; Title:'Form field properties';
      Description:'Read a field’s options and widget position in displayed page points.';
      Arguments:'doc:i field:s!'; ReadOnly:True; Compact:False),
    (Name:'form_set_props'; Title:'Set form field properties';
      Description:'Change field properties. A widget rectangle uses displayed page points from the upper left.';
      Arguments:'doc:i field:s fields:a name:s tooltip:s rect:a read_only:b required:b locked:b multiline:b '+
        'max_length:i align:s default:s flags:o rotation:i caption:s options:a'; ReadOnly:False; Compact:False),
    (Name:'form_delete_field'; Title:'Delete a form field'; Description:'Remove a field, or one widget, from the form and page.';
      Arguments:'doc:i field:s! widget:i'; ReadOnly:False; Compact:False),
    (Name:'form_tab_order'; Title:'Inspect or set page tab order';
      Description:'Read or set row, column, structure or annotation order for the selected pages.';
      Arguments:'doc:i pages:p order:s'; ReadOnly:False; Compact:False),
    (Name:'form_export_data'; Title:'Export form values'; Description:'Export named field values as JSON.';
      Arguments:'doc:i out:s'; ReadOnly:True; Compact:False),
    (Name:'form_import_data'; Title:'Import form values'; Description:'Apply named field values from JSON in one undo step.';
      Arguments:'doc:i path:s values:o';
      ReadOnly:False; Compact:False),
    (Name:'doc_export_data'; Title:'Export comments or form data';
      Description:'Write comments and form values to XFDF or FDF. Export form values as XML, CSV or tab-delimited text, or XFA datasets as XML or XDP.';
      Arguments:'doc:i path:s! what:s selected:a'; ReadOnly:False; Compact:False),
    (Name:'doc_import_data'; Title:'Import comments or form data';
      Description:'Import comments from XFDF, FDF or PDF, form values from form data files, and XFA datasets from XML or XDP.';
      Arguments:'doc:i path:s! password:s'; ReadOnly:False; Compact:False)
  );
  SessionSpecs: array[0..4] of TToolSpec = (
    (Name:'doc_rename'; Title:'Rename document'; Description:'Rename a saved file in place, preserving its extension and open history.';
      Arguments:'doc:i name:s!'; ReadOnly:False; Compact:False),
    (Name:'doc_reload'; Title:'Reload document'; Description:'Load the file from disk again. Refuses dirty documents unless changes are explicitly discarded.';
      Arguments:'doc:i discard_changes:b password:s'; ReadOnly:False; Compact:False),
    (Name:'doc_close_all'; Title:'Close all PDF documents'; Description:'Close every document after checking for unsaved work.';
      Arguments:'discard_changes:b'; ReadOnly:False; Compact:False),
    (Name:'doc_revisions'; Title:'Saved revisions'; Description:'List the linked PDF revisions and their signature coverage, oldest first.';
      Arguments:'doc:i'; ReadOnly:True; Compact:False),
    (Name:'doc_open_revision'; Title:'Open saved revision'; Description:'Open the selected saved revision as a new tab.';
      Arguments:'doc:i revision:i!'; ReadOnly:False; Compact:False)
  );
  PageSpecs: array[0..3] of TToolSpec = (
    (Name:'page_move'; Title:'Move pages'; Description:'Move selected pages to the specified one-based position.';
      Arguments:'doc:i pages:p! to:i!'; ReadOnly:False; Compact:False),
    (Name:'page_reverse'; Title:'Reverse pages'; Description:'Reverse the selected pages among their current positions.';
      Arguments:'doc:i pages:p'; ReadOnly:False; Compact:False),
    (Name:'page_duplicate'; Title:'Duplicate pages'; Description:'Insert copies after the selected pages or at the specified position.';
      Arguments:'doc:i pages:p! at:i'; ReadOnly:False; Compact:False),
    (Name:'page_replace'; Title:'Replace page content'; Description:'Replace page artwork and boxes while retaining the original annotations, fields and destinations.';
      Arguments:'doc:i pages:p! path:s! from_pages:p password:s'; ReadOnly:False; Compact:False)
  );
  MetaSpecs: array[0..1] of TToolSpec = (
    (Name:'tool_search'; Title:'Search tool catalog'; Description:'List supported automation tools matching the query.';
      Arguments:'query:s'; ReadOnly:True; Compact:True),
    (Name:'tool_call'; Title:'Call a tool'; Description:'Invoke a supported automation tool by name.';
      Arguments:'name:s! arguments:o'; ReadOnly:False; Compact:True)
  );

function ParseJson(const Data: RawByteString): TJSONData;
var
  Parser: TJSONParser;
  S, Value: UTF8String;
  Ch: Char;
  Depth, At, Count, First, Used: Integer;
  HighUnit, LowUnit: Word;
  Decoded: UnicodeString;
  InString: Boolean;

  function CodeUnit(Start: Integer): Word;
  var
    I: Integer;
    Digit: AnsiChar;
  begin
    if Start > Count - 3 then raise EPdf.Create('Incomplete JSON Unicode escape');
    Result := 0;
    for I := Start to Start + 3 do
    begin
      Digit := UpCase(Data[I]);
      Result := Result shl 4;
      case Digit of
        '0'..'9': Inc(Result, Ord(Digit) - Ord('0'));
        'A'..'F': Inc(Result, Ord(Digit) - Ord('A') + 10);
        else raise EPdf.Create('Invalid JSON Unicode escape');
      end;
    end;
  end;

  procedure CopyUntil(Stop: Integer);
  var
    Bytes: Integer;
  begin
    Bytes := Stop - First;
    if Bytes > 0 then Move(Data[First], S[Used + 1], Bytes);
    Inc(Used, Bytes);
  end;

begin
  if Length(Data) > MaxProtocolBytes then raise EPdf.Create('JSON exceeds the 4 MiB input limit');
  Depth := 0;
  InString := False;
  S := '';
  Used := 0;
  Count := Length(Data);
  First := 1;
  At := 1;
  while At <= Count do
  begin
    Ch := Data[At];
    if InString then
    begin
      if (Ch = '\') and (At < Count) then
      begin
        if Data[At + 1] <> 'u' then Inc(At, 2)
        else
        begin
          HighUnit := CodeUnit(At + 2);
          if HighUnit <= 127 then Inc(At, 6)
          else
          begin
            // FPC 3.2.2 can truncate adjacent escaped multibyte characters.
            if S = '' then SetLength(S, Count);
            CopyUntil(At);
            Inc(At, 6);
            if (HighUnit >= $DC00) and (HighUnit <= $DFFF) then
              raise EPdf.Create('Unexpected low surrogate in JSON Unicode escape');
            SetLength(Decoded, 1);
            Decoded[1] := WideChar(HighUnit);
            if (HighUnit >= $D800) and (HighUnit <= $DBFF) then
            begin
              if (At > Count - 5) or (Data[At] <> '\') or (Data[At + 1] <> 'u') then
                raise EPdf.Create('Missing low surrogate in JSON Unicode escape');
              LowUnit := CodeUnit(At + 2);
              if (LowUnit < $DC00) or (LowUnit > $DFFF) then
                raise EPdf.Create('Invalid low surrogate in JSON Unicode escape');
              SetLength(Decoded, 2);
              Decoded[2] := WideChar(LowUnit);
              Inc(At, 6);
            end;
            Value := UTF8Encode(Decoded);
            Move(Value[1], S[Used + 1], Length(Value));
            Inc(Used, Length(Value));
            First := At;
          end;
        end;
        Continue;
      end;
      if Ch = '"' then InString := False;
    end
    else
      case Ch of
        '"': InString := True;
        '{', '[':
          begin
            Inc(Depth);
            if Depth > 64 then raise EPdf.Create('JSON exceeds the nesting limit');
          end;
        '}', ']':
          begin
            Dec(Depth);
            if Depth < 0 then raise EPdf.Create('Unexpected JSON closing delimiter');
          end;
      end;
    Inc(At);
  end;
  if First = 1 then S := Data
  else
  begin
    CopyUntil(Count + 1);
    SetLength(S, Used);
  end;
  if Copy(S, 1, 3) = #$EF#$BB#$BF then Delete(S, 1, 3);
  Parser := TJSONParser.Create(S, [joUTF8, joStrict]);
  try
    Result := Parser.Parse;
    if Result = nil then raise EPdf.Create('Expected a JSON value');
  finally
    Parser.Free;
  end;
end;

function FindSpec(const Name: string): TToolSpec;
var
  Spec: TToolSpec;
begin
  for Spec in ToolSpecs do
    if Spec.Name = Name then Exit(Spec);
  for Spec in ReviewSpecs do
    if Spec.Name = Name then Exit(Spec);
  for Spec in OcrSpecs do
    if Spec.Name = Name then Exit(Spec);
  for Spec in ContentSpecs do
    if Spec.Name = Name then Exit(Spec);
  for Spec in StructureSpecs do
    if Spec.Name = Name then Exit(Spec);
  for Spec in SessionSpecs do
    if Spec.Name = Name then Exit(Spec);
  for Spec in PageSpecs do
    if Spec.Name = Name then Exit(Spec);
  for Spec in MetaSpecs do
    if Spec.Name = Name then Exit(Spec);
  raise EPdf.Create('Unknown tool ' + Name);
end;

function IsInteger(Value: TJSONData): Boolean;
var
  Unused: Int64;
begin
  Result := (Value.JSONType = jtNumber) and TryStrToInt64(Value.AsString, Unused);
end;

function ArgMatches(Value: TJSONData; Kind: Char): Boolean;
begin
  case Kind of
    'a': Result := Value.JSONType = jtArray;
    'b': Result := Value.JSONType = jtBoolean;
    'i': Result := IsInteger(Value);
    'n': Result := Value.JSONType = jtNumber;
    'o': Result := Value.JSONType = jtObject;
    'p': Result := (Value.JSONType in [jtArray, jtString]) or IsInteger(Value);
    's': Result := Value.JSONType = jtString;
    'u': Result := Value.JSONType in [jtString, jtNumber];
    else Result := False;
  end;
end;

procedure VerifyArgs(const Spec: TToolSpec; Args: TJSONObject);
var
  Fields: TStringArray;
  Field, Name: string;
  I, P: Integer;
  Data: TJSONData;
begin
  I := 0;
  Fields := Spec.Arguments.Split([' ']);
  for Field in Fields do
  begin
    if Field = '' then Continue;
    P := Pos(':', Field);
    Name := Copy(Field, 1, P - 1);
    Data := Args.Find(Name);
    if Data = nil then
    begin
      if Field[Length(Field)] = '!' then raise EPdf.Create('Missing argument ' + Name);
    end
    else
    begin
      Inc(I);
      if not ArgMatches(Data, Field[P + 1]) then raise EPdf.Create('Invalid argument ' + Name);
    end;
  end;
  if I <> Args.Count then raise EPdf.Create('Unexpected arguments for ' + Spec.Name);
end;

function ToolSchema(const Spec: TToolSpec): TJSONObject;
var
  Schema, Properties, FieldType: TJSONObject;
  Required, Choices: TJSONArray;
  Field, Name, Declaration: string;
  P: Integer;
begin
  Result := TJSONObject.Create;
  Result.Add('name', Spec.Name);
  Result.Add('title', Spec.Title);
  Result.Add('description', Spec.Description);
  Result.Add('annotations', TJSONObject.Create(['readOnlyHint', Spec.ReadOnly]));
  Schema := TJSONObject.Create;
  Result.Add('inputSchema', Schema);
  Schema.Add('type', 'object');
  Schema.Add('additionalProperties', False);
  Properties := TJSONObject.Create;
  Schema.Add('properties', Properties);
  Required := TJSONArray.Create;
  Schema.Add('required', Required);
  for Field in Spec.Arguments.Split([' ']) do
  begin
    if Field = '' then Continue;
    P := Pos(':', Field);
    Name := Copy(Field, 1, P - 1);
    FieldType := TJSONObject.Create;
    Properties.Add(Name, FieldType);
    case Field[P + 1] of
      'a': Declaration := 'array';
      'b': Declaration := 'boolean';
      'i': Declaration := 'integer';
      'n': Declaration := 'number';
      'o': Declaration := 'object';
      's': Declaration := 'string';
      else Declaration := '';
    end;
    if Declaration <> '' then FieldType.Add('type', Declaration)
    else
    begin
      Choices := TJSONArray.Create;
      if Field[P + 1] = 'u' then
      begin
        Choices.Add(TJSONObject.Create(['type', 'string']));
        Choices.Add(TJSONObject.Create(['type', 'number']));
      end
      else
      begin
        Choices.Add(TJSONObject.Create(['type', 'array', 'items', TJSONObject.Create(['type', 'integer'])]));
        Choices.Add(TJSONObject.Create(['type', 'string']));
        Choices.Add(TJSONObject.Create(['type', 'integer']));
        FieldType.Add('description', 'One-based page numbers, or a range such as 1,3,5-8.');
      end;
      FieldType.Add('anyOf', Choices);
    end;
    if Field[Length(Field)] = '!' then Required.Add(Name);
    if (Spec.Name = 'ocr_review_apply') and (Name = 'corrections') then
    begin
      FieldType.Add('maxItems', MaxOcrReviewWords);
      FieldType.Add('items', TJSONObject.Create(['type', 'object', 'additionalProperties', False,
        'required', TJSONArray.Create(['page', 'word', 'text']), 'properties', TJSONObject.Create([
          'page', TJSONObject.Create(['type', 'integer', 'minimum', 1]),
          'word', TJSONObject.Create(['type', 'integer', 'minimum', 1]),
          'text', TJSONObject.Create(['type', 'string'])])]));
    end
    else if (Spec.Name = 'ocr_review_apply') and (Name = 'output_mode') then
      FieldType.Add('enum', TJSONArray.Create(['searchable', 'editable']))
    else if (Spec.Name = 'ocr_words') and (Name = 'region') then
    begin
      FieldType.Add('minItems', 4);
      FieldType.Add('maxItems', 4);
      FieldType.Add('items', TJSONObject.Create(['type', 'number']));
      FieldType.Add('description', 'Display points [x0, y0, x1, y1] from the page top-left. Requires one page.');
    end;
  end;
end;

function ToolList(Compact: Boolean; const Query: string): TJSONArray;
var
  Spec: TToolSpec;
  Filter: string;
  procedure Add(const S: TToolSpec);
  begin
    if Compact and not S.Compact then Exit;
    if (Filter <> '') and (Pos(Filter, LowerCase(S.Name + ' ' + S.Title + ' ' + S.Description)) = 0) then Exit;
    Result.Add(ToolSchema(S));
  end;
begin
  Result := TJSONArray.Create;
  Filter := LowerCase(Query);
  for Spec in ToolSpecs do Add(Spec);
  for Spec in ReviewSpecs do Add(Spec);
  for Spec in OcrSpecs do Add(Spec);
  for Spec in ContentSpecs do Add(Spec);
  for Spec in StructureSpecs do Add(Spec);
  for Spec in SessionSpecs do Add(Spec);
  for Spec in PageSpecs do Add(Spec);
  if Compact then for Spec in MetaSpecs do Add(Spec);
end;

function IntArg(Args: TJSONObject; const Key: string; Default, Lower, Upper: Integer): Integer;
var
  V: TJSONData;
begin
  V := Args.Find(Key);
  if V = nil then Exit(Default);
  Result := RequireInt(V.AsString, Key, Lower, Upper);
end;

function JobPages(Data: TJSONData; Count: Integer): TIntArray;
var
  I: Integer;
  Arr: TJSONArray;
  Seen: array of Boolean;
begin
  if Data = nil then Exit(AllPages(Count));
  if Data.JSONType <> jtArray then Exit(ParsePages(Data.AsString, Count));
  Arr := TJSONArray(Data);
  if (Arr.Count = 0) or (Arr.Count > Count) then raise EPdf.Create('Select at least one page');
  Result := nil;
  SetLength(Seen, Count + 1);
  SetLength(Result, Arr.Count);
  for I := 0 to Arr.Count - 1 do
  begin
    if not IsInteger(Arr[I]) then raise EPdf.Create('Page numbers must be integers');
    Result[I] := RequireInt(Arr[I].AsString, 'page', 1, Count);
    if Seen[Result[I]] then raise EPdf.Create('Page number is duplicated');
    Seen[Result[I]] := True;
  end;
end;

function SessionSummary(Session: TPdfSession): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('doc', Session.Number);
  Result.Add('title', Session.Title);
  Result.Add('path', Session.Path);
  Result.Add('pages', Session.Doc.PageCount);
  Result.Add('dirty', Session.Dirty);
  Result.Add('undo', Session.UndoStep);
  Result.Add('redo', Session.RedoStep);
  Result.Add('version', Session.Version);
end;

constructor TPdfCommands.Create(Workspace: TPdfWorkspace; const BaseRoot: string;
  const ReadRoot: string; const WriteRoot: string);
var
  Lease: TPathLease;

  function CheckRoot(const Name: string): string;
  begin
    Result := '';
    if Name = '' then Exit;
    Lease := TPathLease.Create(Name, '.', False, True);
    try
      Result := Lease.Path;
      if (Length(Result) = 2) and (Result[2] = ':') then Result := Result + '\';
    finally
      Lease.Free;
    end;
  end;

begin
  inherited Create;
  FWorkspace := Workspace;
  FBaseRoot := CheckRoot(BaseRoot);
  FReadRoot := CheckRoot(ReadRoot);
  FWriteRoot := CheckRoot(WriteRoot);
  FFillDateFormat := 'm/d/yyyy';
  FFillDateLanguage := 'auto';
end;

destructor TPdfCommands.Destroy;
begin
  FOcrReviews.Free;
  FRenderer.Free;
  inherited Destroy;
end;

function TPdfCommands.ResolvePath(const Path: string; Writing, Directory: Boolean;
  out Lease, BaseLease: TPathLease): string;
var
  Root: string;
begin
  Lease := nil;
  BaseLease := nil;
  if Writing then Root := FWriteRoot else Root := FReadRoot;
  if (Root = '') and ((FReadRoot <> '') or (FWriteRoot <> '')) then
    raise EPdf.Create('This operation has no filesystem authority');
  if Root = '' then Root := FBaseRoot;
  if Root = '' then Exit(AbsolutePath(Path));
  try
    if (FBaseRoot <> '') and not SamePath(FBaseRoot, Root) then
    begin
      BaseLease := TPathLease.Create(FBaseRoot, Path, Writing, Directory);
      Lease := TPathLease.Create(Root, BaseLease.Path, Writing, Directory);
    end
    else
      Lease := TPathLease.Create(Root, Path, Writing, Directory);
    Result := Lease.Path;
  except
    FreeAndNil(Lease);
    FreeAndNil(BaseLease);
    raise;
  end;
end;

function TPdfCommands.OpenDetached(const Path, Password: string): TPdfDocument;
var
  Lease, Secondary: TPathLease;
  Name: string;
begin
  Name := ResolvePath(Path, False, False, Lease, Secondary);
  try
    if IsConvertibleSource(Name) and (Password <> '') then raise EPdf.Create('Passwords are supported for PDF inputs');
    Result := TPdfDocument.Create(ReadPdfSource(Name, Lease <> nil, (FReadRoot <> '') or (FWriteRoot <> ''), FCancelled), Password);
  finally
    Lease.Free;
    Secondary.Free;
  end;
end;

function TPdfCommands.OpenDocument(const Path, Password: string): TPdfSession;
var
  Lease, Secondary: TPathLease;
  Name, Location, Fragment: string;
begin
  if (FBaseRoot = '') and (FReadRoot = '') and FileExists(Path) then
  begin
    Location := Path;
    Fragment := '';
  end
  else SplitOpenPath(Path, Location, Fragment);
  Name := ResolvePath(Location, False, False, Lease, Secondary);
  try
    if IsConvertibleSource(Name) then
    begin
      if Password <> '' then raise EPdf.Create('Passwords are supported for PDF inputs');
      Result := FWorkspace.Add(ReadPdfSource(Name, Lease <> nil, (FReadRoot <> '') or (FWriteRoot <> ''), FCancelled),
        '', '', ChangeFileExt(ExtractFileName(Name), '.pdf'));
    end
    else Result := FWorkspace.Open(Name, Password, Lease <> nil, Fragment);
  finally
    Lease.Free;
    Secondary.Free;
  end;
end;

function TPdfCommands.Document(Args: TJSONObject): TPdfSession;
var
  DocId: Integer;
begin
  DocId := IntArg(Args, 'doc', 0, 1, MaxInt);
  if DocId = 0 then Result := FWorkspace.Find('')
  else Result := FWorkspace.Find(IntToStr(DocId));
end;

procedure TPdfCommands.SaveDocument(Session: TPdfSession; const Path: string; Full, FlattenFillSign: Boolean);
var
  Lease, Secondary: TPathLease;
  Name: string;
  Count: Integer;
  Data: TBytes;
begin
  Name := Path;
  if Name = '' then Name := Session.Path;
  Name := ResolvePath(Name, True, False, Lease, Secondary);
  try
    if (FWorkspace.FindPath(Name) <> nil) and (FWorkspace.FindPath(Name) <> Session) then
      raise EPdf.Create('The target path is open in another tab');
    if FlattenFillSign then
    begin
      Data := FlattenFillMarks(Session.Doc, AllPages(Session.Doc.PageCount), Count);
      if Count > 0 then
      begin
        Session.Save(Name, Lease <> nil, Full, 'Lock Fill & Sign items', Data, FWaitForSaveValidation);
        Exit;
      end;
    end;
    Session.Save(Name, Lease <> nil, Full, '', nil, FWaitForSaveValidation);
  finally
    Lease.Free;
    Secondary.Free;
  end;
end;

procedure TPdfCommands.RenameDocument(Session: TPdfSession; const NewName: string);
var
  InputLease, InputBase, OutputLease, OutputBase: TPathLease;
  Target: string;
  Other: TPdfSession;
begin
  Target := RenameTarget(Session.Path, NewName);
  ResolvePath(Session.Path, True, False, InputLease, InputBase);
  try
    Target := ResolvePath(Target, True, False, OutputLease, OutputBase);
    try
      Other := FWorkspace.FindPath(Target);
      if (Other <> nil) and (Other <> Session) then raise EPdf.Create('The new name is in use by another tab');
      Session.RenameTo(Target, InputLease <> nil);
    finally
      OutputLease.Free;
      OutputBase.Free;
    end;
  finally
    InputLease.Free;
    InputBase.Free;
  end;
end;

procedure TPdfCommands.ReloadDocument(Session: TPdfSession; Discard: Boolean; const Password: string);
var
  Lease, Base: TPathLease;
begin
  ResolvePath(Session.Path, False, False, Lease, Base);
  try
    Session.Reload(Discard, Password, Lease <> nil);
  finally
    Lease.Free;
    Base.Free;
  end;
end;

procedure TPdfCommands.SaveData(const Path: string; const Data: TBytes; Overwrite: Boolean);
var
  Lease, Secondary: TPathLease;
  Target: string;
begin
  Target := ResolvePath(Path, True, False, Lease, Secondary);
  try
    if FWorkspace.FindPath(Target) <> nil then
      raise EPdf.Create('The output would overwrite an open document');
    WriteAtomic(Target, Data, Overwrite);
  finally
    Lease.Free;
    Secondary.Free;
  end;
end;

function JsonRect(const Box: TPdfRect): TJSONArray;
begin
  Result := TJSONArray.Create([Box.Left, Box.Bottom, Box.Right, Box.Top]);
end;

function NumberAt(A: TJSONArray; Index: Integer): Double;
begin
  if (Index >= A.Count) or (A[Index].JSONType <> jtNumber) then
    raise EPdf.Create('Numeric coordinates are required');
  Result := A.Floats[Index];
  if IsNan(Result) or IsInfinite(Result) or (Abs(Result) > 1000000) then
    raise EPdf.Create('Coordinate is out of range');
end;

function RectArg(Args: TJSONObject; const Key: string): TPdfRect;
var
  A: TJSONArray;
begin
  if Args.Find(Key) = nil then raise EPdf.Create('Supply a rectangle for ' + Key);
  A := Args.Arrays[Key];
  if A.Count <> 4 then raise EPdf.Create('A rectangle requires four coordinates');
  Result.Left := NumberAt(A, 0);
  Result.Bottom := NumberAt(A, 1);
  Result.Right := NumberAt(A, 2);
  Result.Top := NumberAt(A, 3);
end;

function ColorArg(Args: TJSONObject; const Key, Default: string): LongWord;
var
  S: string;
  RGB: Integer;
begin
  S := Args.Get(Key, Default);
  if (Length(S) <> 7) or (S[1] <> '#') or not TryStrToInt('$' + Copy(S, 2, 6), RGB) then
    raise EPdf.Create('Color must be a six-digit #RRGGBB value');
  Result := RGB;
end;

function TPdfCommands.FillSign(const Tool: string; Args: TJSONObject): TJSONData;
var
  S: TPdfSession;
  Page, I, J, Count, Sources: Integer;
  Data: TBytes;
  Mark: TFillMark;
  Placed: TPlacedFillMark;
  Entries, Positioning, Strokes, Stroke, Coordinates: TJSONArray;
  Lease, Secondary: TPathLease;
  Path, Id, Pattern, Language, TextValue: string;
  Reply: TJSONObject;
  HasImage, Scan: Boolean;
begin
  if Tool = 'fill_sign_date_format' then
  begin
    Pattern := Args.Get('format', FFillDateFormat);
    Language := Args.Get('language', FFillDateLanguage);
    TextValue := FillDate(Pattern, Language);
    FFillDateFormat := Pattern;
    FFillDateLanguage := Language;
    Exit(TJSONObject.Create(['format', Pattern, 'language', Language, 'today', TextValue,
      'presets', TJSONArray.Create(['m/d/yyyy', 'mm/dd/yyyy', 'dd/mm/yyyy', 'yyyy-mm-dd', 'd mmmm yyyy',
        'mmmm d, yyyy', 'ddd, mmm d, yyyy'])]));
  end;
  S := Document(Args);
  if Tool = 'fill_sign_flatten' then
  begin
    Data := FlattenFillMarks(S.Doc, JobPages(Args.Find('pages'), S.Doc.PageCount), Count);
    S.Change('Lock Fill & Sign items', Data);
    Reply := SessionSummary(S);
    Reply.Add('flattened', Count);
    Exit(Reply);
  end;
  Page := IntArg(Args, 'page', 1, 1, S.Doc.PageCount);
  if Tool = 'fill_sign_list' then
  begin
    Entries := TJSONArray.Create;
    try
      for Placed in FillMarksOnPage(S.Doc, Page) do
        Entries.Add(TJSONObject.Create(['id', Placed.Id, 'type', Placed.Kind, 'rect', JsonRect(Placed.Box),
          'locked', Placed.Locked, 'editable', Placed.Editable, 'text', Placed.Text, 'author', Placed.Author,
          'font_size', Placed.FontSize, 'color', '#' + IntToHex(Placed.Color, 6), 'border', Placed.Border,
          'border_color', '#' + IntToHex(Placed.BorderColor, 6), 'border_shape', Placed.BorderShape]));
      Result := Entries;
    except
      Entries.Free;
      raise;
    end;
    Exit;
  end;
  if Tool = 'fill_sign_move' then
  begin
    S.Change('Move or resize Fill & Sign item', MoveFillMark(S.Doc, Page, Args.Strings['id'], RectArg(Args, 'rect')));
    Exit(SessionSummary(S));
  end;
  if Tool = 'fill_sign_delete' then
  begin
    S.Change('Delete Fill & Sign item', DeleteFillMark(S.Doc, Page, Args.Strings['id']));
    Exit(SessionSummary(S));
  end;
  if Tool = 'fill_sign_lock' then
  begin
    S.Change('Lock or unlock Fill & Sign item', LockFillMark(S.Doc, Page, Args.Strings['id'], Args.Booleans['locked']));
    Exit(SessionSummary(S));
  end;
  if Tool = 'fill_sign_edit' then
  begin
    Id := Args.Strings['id'];
    for Placed in FillMarksOnPage(S.Doc, Page) do
      if Placed.Id = Id then
      begin
        Mark := Default(TFillMark);
        Mark.Kind := Placed.Kind;
        Mark.Text := Args.Get('text', Placed.Text);
        Mark.FontSize := Args.Get('font_size', Placed.FontSize);
        Mark.Color := ColorArg(Args, 'color', '#' + IntToHex(Placed.Color, 6));
        Mark.Border := Args.Get('border', Placed.Border);
        Mark.BorderColor := ColorArg(Args, 'border_color', '#' + IntToHex(Placed.BorderColor, 6));
        Mark.BorderShape := Args.Get('border_shape', Placed.BorderShape);
        S.Change('Edit Fill & Sign text', EditFillMark(S.Doc, Page, Id, Mark));
        Exit(SessionSummary(S));
      end;
    raise EPdf.Create('The fill mark was not found');
  end;
  S.Doc.Require(pcComment);
  Mark := Default(TFillMark);
  Mark.Kind := LowerCase(Args.Strings['type']);
  Mark.Text := Args.Get('text', '');
  Mark.Author := Args.Get('author', '');
  Mark.FontSize := Args.Get('font_size', 10.0);
  Mark.Color := ColorArg(Args, 'color', '#000000');
  Mark.Border := Args.Get('border', 0.0);
  Mark.BorderColor := ColorArg(Args, 'border_color', '#' + IntToHex(Mark.Color, 6));
  Mark.BorderShape := Args.Get('border_shape', 'rectangle');
  if (Args.Find('border_color') <> nil) and (Mark.Border <= 0) then
    raise EPdf.Create('A border colour requires a border');
  if (Mark.Kind <> 'text') and (Mark.Kind <> 'date') and ((Args.Find('font_size') <> nil) or
    (Args.Find('border') <> nil) or (Args.Find('border_shape') <> nil)) then
    raise EPdf.Create('Font sizes and borders apply to text and dates');
  Positioning := Args.Arrays['at'];
  if Positioning.Count <> 2 then raise EPdf.Create('A mark location requires two coordinates');
  Mark.X := NumberAt(Positioning, 0);
  Mark.Y := NumberAt(Positioning, 1);
  if Mark.Kind = 'date' then
  begin
    if Args.Find('text') <> nil then raise EPdf.Create('Dates use the date format and language');
    Mark.Text := FillDate(Args.Get('format', FFillDateFormat), Args.Get('language', FFillDateLanguage));
  end
  else if (Args.Find('format') <> nil) or (Args.Find('language') <> nil) then
    raise EPdf.Create('Date formatting applies to dates');
  Scan := Args.Get('scan', False);
  if (Scan or (Args.Find('sensitivity') <> nil)) and (Args.Find('path') = nil) then
    raise EPdf.Create('Choose a signature photo path for scanning');
  if (Args.Find('sensitivity') <> nil) and not Scan then
    raise EPdf.Create('Ink sensitivity applies when scanning a signature photo');
  HasImage := (Args.Find('path') <> nil) or (Args.Find('image_data') <> nil);
  if HasImage or (Args.Find('strokes') <> nil) then
  begin
    if (Mark.Kind <> 'signature') and (Mark.Kind <> 'initials') then
      raise EPdf.Create('Images and drawings apply to signatures and initials');
    Sources := Ord(Args.Find('text') <> nil) + Ord(Args.Find('strokes') <> nil) +
      Ord(Args.Find('image_data') <> nil) + Ord(Args.Find('path') <> nil);
    if Sources <> 1 then raise EPdf.Create('Provide one signature source');
  end;
  if Args.Find('path') <> nil then
  begin
    Path := ResolvePath(Args.Strings['path'], False, False, Lease, Secondary);
    try
      Data := ReadBytes(Path, SignaturePhotoBytes, Lease <> nil);
    finally
      Lease.Free;
      Secondary.Free;
    end;
    if Scan then
      Data := ScanSignaturePhoto(Data, IntArg(Args, 'sensitivity', SignatureInkSensitivity, 0, 100), FCancelled);
    Mark.Image := ReadSignatureImage(Data);
  end
  else if Args.Find('image_data') <> nil then
  begin
    TextValue := Args.Strings['image_data'];
    if Length(TextValue) > MaxProtocolBytes then raise EPdf.Create('The signature image exceeds the data limit');
    Mark.Image := ReadSignatureImage(StringBytes(DecodeStringBase64(TextValue, True)));
  end
  else if Args.Find('strokes') <> nil then
  begin
    Strokes := Args.Arrays['strokes'];
    if (Strokes.Count < 1) or (Strokes.Count > 128) then raise EPdf.Create('Draw between one and 128 signature strokes');
    SetLength(Mark.Strokes, Strokes.Count);
    Count := 0;
    for I := 0 to Strokes.Count - 1 do
    begin
      if Strokes[I].JSONType <> jtArray then raise EPdf.Create('Each stroke requires a list of points');
      Stroke := TJSONArray(Strokes[I]);
      Inc(Count, Stroke.Count);
      if Count > 6000 then raise EPdf.Create('The drawn signature exceeds its point limit');
      SetLength(Mark.Strokes[I], Stroke.Count);
      for J := 0 to Stroke.Count - 1 do
      begin
        if Stroke[J].JSONType <> jtArray then raise EPdf.Create('Each signature point requires two coordinates');
        Coordinates := TJSONArray(Stroke[J]);
        if Coordinates.Count <> 2 then raise EPdf.Create('Each signature point requires two coordinates');
        Mark.Strokes[I][J].X := NumberAt(Coordinates, 0);
        Mark.Strokes[I][J].Y := NumberAt(Coordinates, 1);
      end;
    end;
  end;
  Data := AddFillMark(S.Doc, Page, Mark, Id);
  S.Change('Place Fill & Sign ' + Mark.Kind, Data);
  Reply := SessionSummary(S);
  Reply.Add('id', Id);
  Result := Reply;
end;

function TPdfCommands.Printing(const Tool: string; Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Doc: TPdfDocument;
  Config: TPrintConfig;
  Paper: TPageSize;
  Plan: TIntArray;
  Cells: TPrintCells;
  Cell: TPrintCell;
  Output, Orientation, Binding, Filename: string;
  SheetIndex, Sheets, Page: Integer;
  Preview, Raster: Boolean;
  Bytes: TBytes;
  Image: TPixels;
  Buffer: TMemoryStream;
  Layout: TJSONArray;
  Info: TJSONObject;
begin
  Session := Document(Args);
  Doc := Session.Doc;
  Doc.Require(pcPrint);
  Preview := Tool = 'doc_print_preview';
  Config := DefaultPrint(JobPages(Args.Find('pages'), Doc.PageCount));
  Config.Scale := PrintScale(Args.Get('scaling', 'fit'));
  Config.CustomPercent := Args.Get('scale', 100.0);
  Config.Mode := PrintMode(Args.Get('mode', 'single'));
  Config.Collate := Args.Get('collate', True);
  Config.Copies := IntArg(Args, 'copies', 1, 1, 999);
  Config.Columns := IntArg(Args, 'cols', 2, 1, 99);
  Config.Rows := IntArg(Args, 'rows', 2, 1, 99);
  Config.BookletSide := BookletSide(Args.Get('booklet_side', 'both'));
  Binding := Args.Get('binding', 'left');
  if (Binding <> 'left') and (Binding <> 'right') then raise EPdf.Create('Choose left or right booklet binding');
  Config.RightBinding := Binding = 'right';
  Config.Borders := Args.Get('border', False);
  Config.Gray := Args.Get('grayscale', False);
  Config.Marks := Args.Get('marks', True);
  Config.Reverse := Args.Get('reverse', False);
  Config.OddOnly := Args.Get('odd', False);
  Config.EvenOnly := Args.Get('even', False);
  Config.Margin := Args.Get('margin', 0.0);
  Config.HasArea := Args.Find('area') <> nil;
  if Config.HasArea then Config.Area := RectArg(Args, 'area');
  Output := Args.Get('out', '');
  Filename := Args.Get('printer', '');
  if (Output <> '') and (Filename <> '') then raise EPdf.Create('Choose a printer or a file');
  if not Preview and (Output = '') then
  begin
    if (Args.Find('paper') <> nil) or (Args.Find('orientation') <> nil) then
      raise EPdf.Create('Set paper size and orientation in the Windows printer preferences');
    Config.DPI := IntArg(Args, 'dpi', 300, 72, 600);
    PrintDocument(Doc, Session.Title, Filename, Config);
    Exit(TJSONObject.Create(['submitted', True]));
  end;
  Plan := PrintPlan(Config);
  Page := 1;
  for SheetIndex in Plan do if SheetIndex > 0 then
  begin
    Page := SheetIndex;
    Break;
  end;
  Orientation := Args.Get('orientation', 'auto');
  if (Orientation = 'auto') and (Config.Mode in [pmBooklet, pmTwoUp]) then Orientation := 'landscape';
  Paper := PrintPaper(Doc, Page, Args.Get('paper', 'letter'), Orientation);
  Sheets := PrintSheetCount(Plan, Config);
  if FRenderer = nil then FRenderer := TPdfRenderClient.Create(FCancelled);
  if not Preview then
  begin
    Raster := Args.Get('as_image', Config.Gray or Config.HasArea or
      not ([pcCopy, pcPrintHigh] <= Doc.Access.Allowed));
    if pcPrintHigh in Doc.Access.Allowed then Page := 300 else Page := 150;
    Config.DPI := IntArg(Args, 'dpi', Page, 72, 600);
    Bytes := ExportPrintPdf(Doc, FRenderer, Config, Paper, Raster);
    if Assigned(FCancelled) and FCancelled() then raise EPdf.Create('Print export cancelled');
    SaveData(Output, Bytes);
    Exit(TJSONObject.Create(['out', Output, 'sheets', Sheets * Config.Copies, 'as_image', Raster]));
  end;
  Config.DPI := IntArg(Args, 'dpi', 72, 12, 150);
  SheetIndex := IntArg(Args, 'sheet', 1, 1, Sheets);
  Image := RenderPrintSheet(Doc, FRenderer, Config, Plan, SheetIndex, Paper, Config.DPI);
  Cells := PrintSheet(Doc, Config, Plan, SheetIndex, Paper);
  Info := TJSONObject.Create(['sheet', SheetIndex, 'sheets', Sheets, 'width', Image.Width, 'height', Image.Height]);
  try
    Layout := TJSONArray.Create;
    Info.Add('placements', Layout);
    for Cell in Cells do
      if Cell.Page > 0 then Layout.Add(TJSONObject.Create(['page', Cell.Page, 'rect', JsonRect(Cell.Bounds),
        'clip', JsonRect(Cell.Clip), 'area', JsonRect(Cell.Area)]));
    Buffer := TMemoryStream.Create;
    try
      PixelsToPng(Image, Buffer);
      SetLength(Bytes, Buffer.Size);
      Move(Buffer.Memory^, Bytes[0], Buffer.Size);
    finally
      Buffer.Free;
    end;
    if Output <> '' then
    begin
      SaveData(Output, Bytes);
      Info.Add('out', Output);
    end
    else
    begin
      if Length(Bytes) > MaxProtocolBytes div 2 then raise EPdf.Create('Specify out for the larger preview');
      Info.Add('png_base64', EncodeStringBase64(BytesString(Bytes)));
    end;
    Result := Info;
  except
    Info.Free;
    raise;
  end;
end;

function TPdfCommands.View(const Tool: string; Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Doc: TPdfDocument;
  A, Rects, Options: TJSONArray;
  Info: TJSONObject;
  Labels: TStringArray;
  Pages: TIntArray;
  Found: TTextMatches;
  Match: TTextMatch;
  Box: TPdfRect;
  B: TBookmark;
  F: TFormField;
  L: TPdfLayer;
  S, Query, Target, FormatName: string;
  W: UnicodeString;
  I, P, N, J, Units, Words, Limit, Rotation, Width, Height: Integer;
  PageList: TIntArray;
  Display: TPdfAffine;
  InWord: Boolean;
  Dpi: Double;
  Size: TPageSize;
  Pixel: TPixels;
  Data: TBytes;
begin
  Session := Document(Args);
  Doc := Session.Doc;
  if Tool = 'doc_info' then
  begin
    Info := InspectPdf(Doc, Args.Get('fonts', False));
    Info.Add('doc', Session.Number);
    Info.Add('dirty', Session.Dirty);
    Exit(Info);
  end;
  if Tool = 'page_render' then
  begin
    Doc.Require(pcCopy);
    P := IntArg(Args, 'page', 1, 1, Doc.PageCount);
    Dpi := Args.Get('dpi', 144.0);
    if IsNan(Dpi) or (Dpi < 1) or (Dpi > 1200) then raise EPdf.Create('DPI must be from 1 to 1200');
    Size := Doc.PageSize(P);
    Rotation := IntArg(Args, 'rotation', 0, -360, 360);
    if Rotation mod 90 <> 0 then raise EPdf.Create('Rotation must be a multiple of 90 degrees');
    Rotation := ((Rotation mod 360 + 360) mod 360) div 90;
    if Odd(Rotation) then
    begin
      Dpi := Dpi / 72;
      Width := Max(1, Round(Min(Size.Height * Dpi, 1000001)));
      Height := Max(1, Round(Min(Size.Width * Dpi, 1000001)));
    end
    else
    begin
      Width := Max(1, Round(Min(Size.Width * Dpi / 72, 1000001)));
      Height := Max(1, Round(Min(Size.Height * Dpi / 72, 1000001)));
    end;
    if FRenderer = nil then FRenderer := TPdfRenderClient.Create(FCancelled);
    Pixel := FRenderer.Render(Doc.Bytes, Doc.Password, P, Width, Height, Rotation, Rect(0, 0, Width, Height));
    Target := Args.Get('out', '');
    FormatName := LowerCase(Args.Get('format', 'png'));
    if (Target = '') and (FormatName <> 'png') then
      raise EPdf.Create('Specify an output file for raster formats other than PNG');
    Data := EncodeRaster(Pixel, FormatName);
    if Target <> '' then SaveData(Target, Data);
    Info := TJSONObject.Create(['image', FormatName, 'width', Width, 'height', Height]);
    if Target = '' then Info.Add('data', EncodeStringBase64(BytesString(Data)))
    else Info.Add('out', Target);
    Exit(Info);
  end;
  if Tool = 'attachment_save' then
  begin
    SaveData(Args.Strings['out'], Doc.Attachment(IntArg(Args, 'index', 0, 1, 10000)));
    Exit(TJSONObject.Create(['out', Args.Strings['out']]));
  end;
  if Tool = 'text_find' then
  begin
    Doc.Require(pcCopy);
    Query := Args.Strings['query'];
    if Trim(Query) = '' then raise EPdf.Create('Enter text to find');
    Pages := JobPages(Args.Find('pages'), Doc.PageCount);
    Limit := IntArg(Args, 'limit', 250, 1, 10000);
    A := TJSONArray.Create;
    Info := TJSONObject.Create(['query', Query, 'matches', A]);
    try
      N := 0;
      for P in Pages do
      begin
        Found := Doc.SearchPage(P, Query, Min(10000, Limit - N + 1), Args.Get('case_sensitive', False),
          Args.Get('whole_word', False));
        for Match in Found do
        begin
          if N >= Limit then Break;
          Rects := TJSONArray.Create;
          A.Add(TJSONObject.Create(['page', P, 'start', Match.Start, 'length', Match.Count,
            'rects', Rects]));
          for Box in Match.Rects do Rects.Add(JsonRect(Box));
          Inc(N);
        end;
        if N >= Limit then Break;
      end;
      Info.Add('count', N);
      Info.Add('complete', N < Limit);
      Exit(Info);
    except
      Info.Free;
      raise;
    end;
  end;
  A := TJSONArray.Create;
  try
    case Tool of
      'text_extract', 'text_word_count':
        begin
          if Args.Find('page') <> nil then
          begin
            if Args.Find('pages') <> nil then raise EPdf.Create('Supply page or pages');
            Pages := TIntArray.Create(IntArg(Args, 'page', 1, 1, Doc.PageCount));
          end
          else Pages := JobPages(Args.Find('pages'), Doc.PageCount);
          N := 0;
          for P in Pages do
          begin
            S := Doc.Text(P);
            Inc(N, Length(S));
            if N > 16 * 1024 * 1024 then raise EPdf.Create('Text output exceeds the size limit');
            if Tool = 'text_extract' then
              A.Add(TJSONObject.Create(['page', P, 'label', Doc.PageLabel(P), 'text', S]))
            else
            begin
              W := UTF8Decode(S);
              InWord := False;
              Words := 0;
              Units := 0;
              for J := 1 to Length(W) do
              begin
                if not ((Ord(W[J]) >= $DC00) and (Ord(W[J]) <= $DFFF)) then Inc(Units);
                if Ord(W[J]) <= 32 then InWord := False
                else if not InWord then
                begin
                  InWord := True;
                  Inc(Words);
                end;
              end;
              A.Add(TJSONObject.Create(['page', P, 'words', Words, 'characters', Units]));
            end;
          end;
        end;
      'page_labels':
        for I := 1 to Doc.PageCount do A.Add(Doc.PageLabel(I));
      'bookmark_list':
      begin
        I := 0;
        for B in Doc.Bookmarks do
        begin
          Inc(I);
          A.Add(TJSONObject.Create(['index', I, 'title', B.Title, 'page', B.Page, 'parent', B.Parent + 1]));
        end;
      end;
      'attachment_list':
        begin
          Labels := Doc.AttachmentNames;
          for I := 0 to High(Labels) do A.Add(TJSONObject.Create(['index', I + 1, 'name', Labels[I]]));
        end;
      'layer_list':
        begin
          I := 0;
          for L in PdfLayers(Doc) do
          begin
            Inc(I);
            A.Add(TJSONObject.Create(['index', I, 'name', L.Name, 'visible', L.Visible, 'locked', L.Locked]));
          end;
        end;
      'form_fields':
        begin
          P := IntArg(Args, 'page', 0, 1, Doc.PageCount);
          if P > 0 then PageList := TIntArray.Create(P) else PageList := AllPages(Doc.PageCount);
          for P in PageList do
          begin
            N := 0;
            Display := Doc.DisplayMatrix(P);
            for F in Doc.FormFields(P) do
            begin
              if A.Count >= 50000 then raise EPdf.Create('The form exceeds the field listing limit');
              Inc(N);
              Options := TJSONArray.Create;
              for S in F.Options do Options.Add(S);
              case F.Kind of
                1: FormatName := 'button'; 2: FormatName := 'checkbox'; 3: FormatName := 'radio';
                4: FormatName := 'combo'; 5: FormatName := 'list'; 6: FormatName := 'text';
                7: FormatName := 'signature';
                else FormatName := 'unknown';
              end;
              A.Add(TJSONObject.Create(['name', F.Name, 'value', F.Value, 'kind', F.Kind, 'type', FormatName,
                'export_value', F.ExportValue, 'flags', F.Flags, 'rect', JsonRect(MapBox(Display, F.Bounds)),
                'read_only', (F.Flags and 1) <> 0, 'required', (F.Flags and 2) <> 0,
                'page', P, 'page_index', N, 'tooltip', F.Tooltip, 'options', Options]));
              Options := TJSONArray.Create;
              for J in F.Selected do Options.Add(J);
              A.Objects[A.Count - 1].Add('selected', Options);
            end;
          end;
        end;
      else raise EPdf.Create('Unknown inspection tool ' + Tool);
    end;
    Result := A;
  except
    A.Free;
    raise;
  end;
end;

function TPdfCommands.Structure(const Tool: string; Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Doc, Other, Filled: TPdfDocument;
  Name, Input, Target, Operation, FormatName: string;
  Lease, Secondary: TPathLease;
  Attachment, Changed: TBytes;
  Info, Selection: TJSONObject;
  Definition: TFormDefinition;
  SignatureOptions: TSignatureOptions;
  A, Repairs: TJSONArray;
  Names: TStringArray;
  Pages: TIntArray;
  Seen: TStringList;
  Payload: TJSONData;
  I, FieldsCount, CommentsCount, XfaElements: Integer;
  ReviewData, SourceObjects: TQPdf;
  Annotations: TQObj;
  XfaRecovered: Boolean;
begin
  Session := Document(Args);
  Doc := Session.Doc;
  case Tool of
    'doc_initial_view':
      begin
        if Args.Count > Ord(Args.Find('doc') <> nil) then
          Session.Change('Set initial view', UpdateInitialView(Doc, Args));
        Info := SessionSummary(Session);
        try
          Info.Add('initial_view', ReadInitialView(Session.Doc));
          Exit(Info);
        except
          Info.Free;
          raise;
        end;
      end;
    'bookmark_add', 'bookmark_edit', 'bookmark_delete':
      begin
        Operation := Copy(Tool, 10, MaxInt);
        Session.Change('Bookmark ' + Operation, EditBookmarks(Doc, Operation, Args.Get('title', ''),
          IntArg(Args, 'index', 0, 1, 30000), IntArg(Args, 'parent', 0, 0, 30000),
          IntArg(Args, 'page', 0, 1, Doc.PageCount)));
      end;
    'attachment_add':
      begin
        Doc.Require(pcModify);
        Input := ResolvePath(Args.Strings['path'], False, False, Lease, Secondary);
        try
          Attachment := ReadBytes(Input, 128 * 1024 * 1024, Lease <> nil);
        finally
          Lease.Free;
          Secondary.Free;
        end;
        Name := Args.Get('name', ExtractFileName(Input));
        Session.Change('Embed attachment', AddAttachment(Doc, Name, Args.Get('description', ''), Attachment));
      end;
    'attachment_delete':
      Session.Change('Remove attachment', RemoveAttachment(Doc, Args.Strings['name']));
    'doc_set_language':
      Session.Change('Set document language', SetDocumentLanguage(Doc, Args.Strings['language']));
    'doc_sanitize':
      Session.Change('Sanitize document', SanitizePdf(Doc, Args.Get('metadata', True),
        Args.Get('attachments', True), Args.Get('actions', True)));
    'sign_validate':
      Exit(VerifySignatures(Doc));
    'sign_document':
      begin
        Doc.Require(pcModify);
        if (Args.Find('path') <> nil) and (Args.Find('id') <> nil) then
          raise EPdf.Create('Supply one certificate file or digital ID');
        SignatureOptions := Default(TSignatureOptions);
        SignatureOptions.Page := IntArg(Args, 'page', 0, 1, Doc.PageCount);
        SignatureOptions.Field := Args.Get('field', '');
        SignatureOptions.Reason := Args.Get('reason', '');
        SignatureOptions.HasRectangle := Args.Find('rect') <> nil;
        if SignatureOptions.HasRectangle then
        begin
          if SignatureOptions.Page = 0 then SignatureOptions.Page := 1;
          SignatureOptions.Rectangle := MapBox(Invert(Doc.DisplayMatrix(SignatureOptions.Page)), RectArg(Args, 'rect'));
        end;
        Input := Args.Get('id', Args.Get('path', ''));
        Target := Args.Get('out', '');
        if Target <> '' then
        begin
          Target := ResolvePath(Target, True, False, Lease, Secondary);
          try
            if (FWorkspace.FindPath(Target) <> nil) and (FWorkspace.FindPath(Target) <> Session) then
              raise EPdf.Create('That output file is open in another tab');
          finally
            Lease.Free;
            Secondary.Free;
          end;
        end;
        if StartsText('windows:', Input) then
          Attachment := SignWithWindowsId(Doc, Input, SignatureOptions)
        else
        begin
          Input := ResolvePath(Input, False, False, Lease, Secondary);
          try
            Attachment := ReadBytes(Input, 16 * 1024 * 1024, Lease <> nil);
          finally
            Lease.Free;
            Secondary.Free;
          end;
          Attachment := SignWithPfx(Doc, Attachment, Args.Get('password', ''), SignatureOptions);
        end;
        Session.Change('Sign with certificate', Attachment);
        if Target <> '' then SaveDocument(Session, Target);
      end;
    'form_create':
      begin
        Definition := Default(TFormDefinition);
        Definition.Name := Args.Strings['name'];
        Definition.Kind := Args.Strings['type'];
        Definition.Initial := Args.Get('value', '');
        Definition.LabelText := Args.Get('label', '');
        Definition.Bounds := RectArg(Args, 'rect');
        Definition.ReadOnly := Args.Get('read_only', False);
        Definition.Required := Args.Get('required', False);
        Definition.Multiline := Args.Get('multiline', False);
        Definition.EditableChoice := Args.Get('editable', False);
        Definition.MultiSelect := Args.Get('multi_select', False);
        if Args.Find('options') <> nil then
        begin
          A := Args.Arrays['options'];
          if A.Count > 256 then raise EPdf.Create('A field supports up to 256 options');
          SetLength(Definition.Choices, A.Count);
          for I := 0 to A.Count - 1 do
          begin
            if A[I].JSONType <> jtString then raise EPdf.Create('Field options must be strings');
            Definition.Choices[I] := A.Strings[I];
          end;
        end;
        Session.Change('Create form field', CreateFormField(Doc, IntArg(Args, 'page', 1, 1,
          Doc.PageCount), Definition));
      end;
    'form_properties': Exit(GetFieldProperties(Doc, Args.Strings['field']));
    'form_set_props':
      begin
        if (Args.Find('field') = nil) = (Args.Find('fields') = nil) then
          raise EPdf.Create('Specify a field or a list of fields');
        if Args.Count <= 1 + Ord(Args.Find('doc') <> nil) then raise EPdf.Create('Provide at least one field property');
        if Args.Find('field') <> nil then Names := TStringArray.Create(Args.Strings['field'])
        else
        begin
          A := Args.Arrays['fields'];
          if (A.Count < 1) or (A.Count > 1000) then raise EPdf.Create('Choose 1 to 1000 fields');
          SetLength(Names, A.Count);
          Seen := TStringList.Create;
          try
            Seen.CaseSensitive := True;
            Seen.Sorted := True;
            for I := 0 to A.Count - 1 do
            begin
              if A[I].JSONType <> jtString then raise EPdf.Create('Field names must be text');
              Name := A.Strings[I];
              if Seen.IndexOf(Name) >= 0 then raise EPdf.Create('The field list repeats ' + Name);
              Seen.Add(Name);
              Names[I] := Name;
            end;
          finally
            Seen.Free;
          end;
        end;
        Session.Change('Set field properties', SetFieldProperties(Doc, Names, Args));
      end;
    'form_delete_field': Session.Change('Delete form field', DeleteField(Doc, Args.Strings['field'],
      IntArg(Args, 'widget', 0, 1, 10000)));
    'form_tab_order':
      begin
        Pages := JobPages(Args.Find('pages'), Doc.PageCount);
        if Args.Find('order') <> nil then Session.Change('Set form tab order', SetTabOrder(Doc, Pages, Args.Strings['order']));
        Exit(ListTabOrder(Session.Doc, Pages));
      end;
    'form_export_data':
      begin
        Info := ExportFormData(Doc);
        try
          Target := Args.Get('out', '');
          if Target <> '' then SaveData(Target, StringBytes(Info.FormatJSON));
          Exit(Info);
        except
          Info.Free;
          raise;
        end;
      end;
    'form_import_data':
      begin
        if (Args.Find('path') = nil) = (Args.Find('values') = nil) then
          raise EPdf.Create('Provide a JSON path or an object of field values');
        if Args.Find('values') <> nil then
          Session.Change('Import form values', ImportFormData(Doc, Args.Objects['values']))
        else
        begin
          Input := ResolvePath(Args.Strings['path'], False, False, Lease, Secondary);
          try
            Payload := ParseJson(BytesString(ReadBytes(Input, MaxProtocolBytes, Lease <> nil)));
            try
              if Payload.JSONType <> jtObject then raise EPdf.Create('Form data must contain a JSON object');
              Session.Change('Import form values', ImportFormData(Doc, TJSONObject(Payload)));
            finally
              Payload.Free;
            end;
          finally
            Lease.Free;
            Secondary.Free;
          end;
        end;
      end;
    'doc_export_data':
      begin
        Target := Args.Strings['path'];
        Operation := Args.Get('what', 'all');
        if (Operation <> 'fields') and (Operation <> 'all') and (Operation <> 'comments') then
          raise EPdf.Create('Choose all, comments, or fields for export');
        FormatName := LowerCase(Copy(ExtractFileExt(Target), 2, MaxInt));
        if (Doc.FormType in [2, 3]) and ((FormatName = 'xml') or (FormatName = 'xdp')) and
          (Operation <> 'comments') and (Args.Find('selected') = nil) then
        begin
          Attachment := ExportXfaData(Doc, FormatName = 'xdp', Session.Title, XfaRecovered);
          SaveData(Target, Attachment);
          Repairs := TJSONArray.Create;
          if XfaRecovered then Repairs.Add(TJSONObject.Create(['issue', 'xfa_xml',
            'message', 'Bare ampersands in the embedded XML were escaped during export.']));
          Exit(TJSONObject.Create(['path', Target, 'bytes', Length(Attachment), 'xfa_data', True,
            'comments', 0, 'export_repairs', Repairs]));
        end;
        if (FormatName <> 'xfdf') and (FormatName <> 'fdf') and
          ((Operation = 'comments') or (Args.Find('selected') <> nil)) then
          raise EPdf.Create('Use XFDF or FDF to export comments');
        if Args.Find('selected') <> nil then
        begin
          if Operation = 'fields' then raise EPdf.Create('Selected comments require a comment export');
          A := Args.Arrays['selected'];
          if (A.Count < 1) or (A.Count > 10000) then raise EPdf.Create('Select between 1 and 10,000 comments');
          SetLength(Names, A.Count);
          for I := 0 to High(Names) do
          begin
            if A[I].JSONType <> jtObject then raise EPdf.Create('A comment selection needs a page and id');
            Selection := A.Objects[I];
            if (Selection.Find('page') = nil) or (Selection.Find('id') = nil) then
              raise EPdf.Create('A comment selection needs a page and id');
            Name := Selection.Strings['id'];
            if (Name = '') or (Length(Name) > 4096) then raise EPdf.Create('Invalid comment identifier');
            Names[I] := IntToStr(IntArg(Selection, 'page', 0, 1, Doc.PageCount)) + ':' + Name;
          end;
        end;
        Info := nil;
        ReviewData := nil;
        SourceObjects := nil;
        Annotations := 0;
        FieldsCount := 0;
        CommentsCount := 0;
        Repairs := TJSONArray.Create;
        try
          if Operation <> 'comments' then
          begin
            Info := ExportFormData(Doc);
            FieldsCount := Info.Count;
          end;
          if (Operation <> 'fields') and ((FormatName = 'xfdf') or (FormatName = 'fdf')) then
          begin
            Doc.Require(pcCopy);
            SourceObjects := Doc.OpenObjects;
            ReviewData := TQPdf.Create;
            Annotations := CollectPdfAnnotations(SourceObjects, ReviewData, Names, Repairs);
            CommentsCount := ReviewData.Count(Annotations);
            if (Operation = 'comments') and (CommentsCount = 0) and (Repairs.Count > 0) then
              raise EPdf.Create(Repairs.Objects[0].Strings['message']);
          end;
          Attachment := ExportFormFile(Info, FormatName, Session.Title, ReviewData, Annotations, Repairs);
          SaveData(Target, Attachment);
          Info.Free;
          Info := nil;
          Result := TJSONObject.Create(['path', Target, 'bytes', Length(Attachment), 'fields', FieldsCount,
            'comments', CommentsCount, 'export_repairs', Repairs]);
          Repairs := nil;
          Exit;
        finally
          Info.Free;
          SourceObjects.Free;
          ReviewData.Free;
          Repairs.Free;
        end;
      end;
    'doc_import_data':
      begin
        Input := ResolvePath(Args.Strings['path'], False, False, Lease, Secondary);
        try
          if SameText(ExtractFileExt(Input), '.pdf') then Attachment := ReadBytes(Input, MaxPdfBytes, Lease <> nil)
          else Attachment := ReadBytes(Input, MaxXfaData, Lease <> nil);
        finally
          Lease.Free;
          Secondary.Free;
        end;
        if (Doc.FormType in [2, 3]) and TryImportXfaData(Doc, Attachment, Changed, XfaElements) then
        begin
          Session.Change('Import XFA data', Changed);
          Info := SessionSummary(Session);
          Info.Add('xfa_data', True);
          Info.Add('xfa_elements', XfaElements);
          Info.Add('comments', 0);
          Info.Add('filled_fields', 0);
          Info.Add('import_repairs', TJSONArray.Create([TJSONObject.Create(['issue', 'xfa_layout',
            'message', 'The datasets were updated. The displayed PDF pages and form scripts need an XFA viewer.'])]));
          Exit(Info);
        end;
        Info := nil;
        ReviewData := nil;
        SourceObjects := nil;
        Other := nil;
        Filled := nil;
        Annotations := 0;
        CommentsCount := 0;
        FieldsCount := 0;
        Repairs := TJSONArray.Create;
        try
          if Pos('%PDF-', BytesString(Copy(Attachment, 0, 1024))) > 0 then
          begin
            Other := TPdfDocument.Create(Attachment, Args.Get('password', ''));
            Other.Require(pcCopy);
            SourceObjects := Other.OpenObjects;
            ReviewData := TQPdf.Create;
            Annotations := CollectPdfAnnotations(SourceObjects, ReviewData, nil, Repairs);
          end
          else Info := ReadFormFile(Attachment, ReviewData, Annotations, Repairs);
          Attachment := Doc.Bytes;
          if (Info <> nil) and (Info.Count > 0) then
          begin
            Attachment := ImportFormData(Doc, Info);
            FieldsCount := Info.Count;
          end;
          if (ReviewData <> nil) and (ReviewData.Count(Annotations) > 0) then
          begin
            if FieldsCount > 0 then Filled := TPdfDocument.Create(Attachment, Doc.Password);
            if Filled <> nil then Attachment := ImportAnnotations(Filled, ReviewData, Annotations, Repairs, CommentsCount)
            else Attachment := ImportAnnotations(Doc, ReviewData, Annotations, Repairs, CommentsCount);
          end;
          if (FieldsCount = 0) and (CommentsCount = 0) then
          begin
            if Repairs.Count > 0 then raise EPdf.Create(Repairs.Objects[0].Strings['message']);
            raise EPdf.Create('There are no comments or form values in this file');
          end;
          Session.Change('Import PDF data', Attachment);
          Payload := SessionSummary(Session);
          TJSONObject(Payload).Add('filled_fields', FieldsCount);
          TJSONObject(Payload).Add('comments', CommentsCount);
          TJSONObject(Payload).Add('import_repairs', Repairs);
          Repairs := nil;
          Exit(Payload);
        finally
          Info.Free;
          ReviewData.Free;
          SourceObjects.Free;
          Other.Free;
          Filled.Free;
          Repairs.Free;
        end;
      end;
    'accessibility_figures': Exit(AccessibilityFigures(Doc));
    'accessibility_autotag_form_fields':
      begin
        Session.Change('Tag form fields', TagFormFields(Doc));
        I := UntaggedFormWidgetCount(Session.Doc);
        if I = 0 then Name := 'passed' else Name := 'failed';
        Exit(TJSONObject.Create(['status', Name, 'remaining_findings', I,
          'note', 'The new tags describe form widgets. Other content can be reviewed separately.']));
      end;
    'accessibility_fix':
      begin
        Name := Args.Strings['rule'];
        Changed := FixAccessibility(Doc, Name, Args.Get('value', ''), Session.Title, Operation);
        Session.Change(Operation, Changed);
        Exit(TJSONObject.Create(['rule', Name, 'status', AccessibilityRuleStatus(Session.Doc, Name)]));
      end;
    'accessibility_set_alt':
      begin
        I := IntArg(Args, 'figure', 0, 1, High(Integer));
        if Args.Get('decorative', False) then
          Session.Change('Mark figure as decorative', MarkFigureDecorative(Doc, I))
        else Session.Change('Set alternate text', SetFigureAltText(Doc, I, Args.Get('alt', '')));
        Exit(AccessibilityFigures(Session.Doc));
      end;
    'accessibility_check', 'doc_compare':
      begin
        if Tool = 'accessibility_check' then Info := AccessibilityChecks(Doc)
        else
        begin
          Other := OpenDetached(Args.Strings['path'], Args.Get('password', ''));
          try
            Pages := nil;
            if Args.Find('pages') <> nil then Pages := JobPages(Args.Find('pages'), Other.PageCount);
            Info := ComparePdf(Doc, Other, Args.Get('visual', True), Args.Get('text', True),
              IntArg(Args, 'limit', 500, 1, 5000), 0, Pages);
          finally
            Other.Free;
          end;
        end;
        try
          Target := Args.Get('out', '');
          if Target <> '' then SaveData(Target, StringBytes(Info.FormatJSON));
          Exit(Info);
        except
          Info.Free;
          raise;
        end;
      end;
    else raise EPdf.Create('Unknown structure operation ' + Tool);
  end;
  Result := SessionSummary(Session);
end;

function TPdfCommands.Content(const Tool: string; Args: TJSONObject): TJSONData;
var
  S: TPdfSession;
  Doc: TPdfDocument;
  Name, FileName, Target: string;
  Warnings: TStringArray;
  WarningText: string;
  Files, Data: TBytes;
  Lease, Secondary: TPathLease;
  Frames: TPixelFrames;
  P, CurrentSize: Integer;
  Item: TTextObject;
  List: TJSONArray;
  R: TPdfRect;
  Style: TPdfTextStyle;
  Spec: TPageDecoration;
  Pages: TIntArray;
  Info: TJSONObject;
  Replacement: TTextReplaceOptions;
  ReplaceReport: TTextReplaceReport;
  Skip: TTextReplaceSkip;
  Refusal: string;
  Skipped: TJSONObject;
  ChangedPages, Refusals: TJSONArray;
  SkipCount, Version: Integer;

  function ReadImage(const Input: string): TPixelFrames;
  begin
    FileName := ResolvePath(Input, False, False, Lease, Secondary);
    try
      Files := ReadBytes(FileName, 128 * 1024 * 1024, Lease <> nil);
    finally
      Lease.Free;
      Secondary.Free;
    end;
    Result := DecodeFrames(Files);
  end;

begin
  if Tool = 'doc_create' then
  begin
    Name := LowerCase(Args.Get('from', 'blank'));
    if Name = 'blank' then
      Data := BlankPdf(Args.Get('width', 612.0), Args.Get('height', 792.0))
    else if Name = 'text' then
      Data := TextPdf(Args.Get('text', ''), Args.Get('width', 612.0), Args.Get('height', 792.0),
        DefaultTextStyle)
    else if (Name = 'image') or (Name = 'images') then
      Data := ImagePdf(ReadImage(Args.Get('path', '')), IntArg(Args, 'dpi', 144, 36, 1200))
    else if Name = 'file' then
    begin
      FileName := Args.Get('path', '');
      if not IsConvertibleSource(FileName) then raise EPdf.Create('Choose a text, image, or Office file');
      Exit(SessionSummary(OpenDocument(FileName, '')));
    end
    else raise EPdf.Create('Choose blank, text, image, or file as the document source');
    Exit(SessionSummary(FWorkspace.Add(Data, '')));
  end;
  S := Document(Args);
  Doc := S.Doc;
  P := IntArg(Args, 'page', 1, 1, Doc.PageCount);
  if Tool = 'content_list' then
  begin
    List := TJSONArray.Create;
    try
      for Item in PageTextObjects(Doc, P, Args.Get('paragraph', False)) do
        List.Add(TJSONObject.Create(['object', Item.Number, 'text', Item.Content,
          'rect', JsonRect(Item.Bounds), 'generation', S.Version]));
      Exit(List);
    except
      List.Free;
      raise;
    end;
  end;
  case Tool of
    'text_edit':
      begin
        if IntArg(Args, 'generation', S.Version, 0, MaxInt) <> S.Version then
          raise EPdf.Create('The PDF changed after this text was selected. Select the paragraph again.');
        S.Change('Edit page text', ReplacePageText(Doc, P, IntArg(Args, 'object', 1, 1, MaxInt),
          Args.Strings['text'], Args.Get('paragraph', False)));
      end;
    'text_replace':
      begin
        Replacement := Default(TTextReplaceOptions);
        Replacement.FindText := Args.Strings['find'];
        Replacement.Replacement := Args.Strings['replace'];
        Replacement.MatchCase := Args.Get('case_sensitive', False);
        Replacement.WholeWords := Args.Get('whole_words', False);
        Replacement.All := Args.Get('all', True);
        Pages := JobPages(Args.Find('pages'), Doc.PageCount);
        Name := 'Replace text';
        if Replacement.All then Name := 'Replace all';
        Version := S.Version;
        S.Change(Name, ReplaceTextMatches(Doc, Pages, Replacement, ReplaceReport));
        ChangedPages := TJSONArray.Create;
        Refusals := TJSONArray.Create;
        Skipped := TJSONObject.Create;
        Info := TJSONObject.Create(['pages', ChangedPages, 'refusals', Refusals, 'skipped_by', Skipped]);
        for P in ReplaceReport.Pages do ChangedPages.Add(P);
        for Refusal in ReplaceReport.Refusals do Refusals.Add(Refusal);
        SkipCount := 0;
        for Skip := Low(TTextReplaceSkip) to High(TTextReplaceSkip) do
        begin
          Skipped.Add(TextReplaceSkipNames[Skip], ReplaceReport.Skipped[Skip]);
          Inc(SkipCount, ReplaceReport.Skipped[Skip]);
        end;
        Info.Add('replaced', ReplaceReport.Replaced);
        Info.Add('skipped', SkipCount);
        Info.Add('changed', Version <> S.Version);
        Exit(Info);
      end;
    'page_add_text':
      begin
        Style := DefaultTextStyle;
        Style.Size := Args.Get('size', Style.Size);
        Style.Font := Args.Get('font', Style.Font);
        Style.RGB := ColorArg(Args, 'color', '#000000');
        S.Change('Add page text', AddContentText(Doc, P, Args.Floats['x'], Args.Floats['y'],
          Args.Strings['text'], Style));
      end;
    'page_add_image':
      begin
        R := RectArg(Args, 'rect');
        Doc.Require(pcModify);
        Frames := ReadImage(Args.Strings['path']);
        if Length(Frames) <> 1 then
          raise EPdf.Create('Create a PDF from the multipage image before inserting its pages');
        S.Change('Add image', AddContentImage(Doc, P, Frames[0], R));
      end;
    'page_add_link':
      S.Change('Add link', AddLink(Doc, P, IntArg(Args, 'to_page', 0, 1, Doc.PageCount),
        Args.Get('url', ''), RectArg(Args, 'rect')));
    'page_crop':
      begin
        Pages := JobPages(Args.Find('pages'), Doc.PageCount);
        R := Default(TPdfRect);
        if not Args.Get('reset', False) then R := RectArg(Args, 'rect');
        S.Change('Crop pages', CropPdf(Doc, Pages, R, Args.Get('reset', False)));
      end;
    'page_flatten_annotations':
      S.Change('Flatten annotations', Doc.FlattenAnnotations(JobPages(Args.Find('pages'), Doc.PageCount),
        Args.Get('for_print', False)));
    'doc_decorate':
      begin
        Spec := Default(TPageDecoration);
        Spec.Kind := Args.Strings['kind'];
        Spec.Text := Args.Get('text', '');
        Spec.Size := Args.Get('size', 12.0);
        Spec.Opacity := Args.Get('opacity', 1.0);
        Spec.Angle := Args.Get('angle', 0.0);
        Spec.FirstNumber := IntArg(Args, 'start', 1, 0, High(Integer));
        Spec.Digits := IntArg(Args, 'digits', 6, 1, 15);
        Spec.RGB := ColorArg(Args, 'color', '#000000');
        S.Change('Page decorations', DecoratePdf(Doc, JobPages(Args.Find('pages'), Doc.PageCount),
          Spec, Args.Get('remove', False)));
      end;
    'doc_reduce':
      begin
        CurrentSize := Length(Doc.Bytes);
        Data := ReducePdf(Doc);
        Target := Args.Get('out', '');
        if Target <> '' then
        begin
          VerifyPdf(Data, Doc.Password);
          SaveData(Target, Data);
        end
        else
          S.Change('Reduce file size', Data);
        Info := SessionSummary(S);
        Info.Add('original_size', CurrentSize);
        Info.Add('output_size', Length(Data));
        Info.Add('reduced', Length(Data) < CurrentSize);
        Exit(Info);
      end;
    'doc_export_text':
      begin
        Target := Args.Strings['out'];
        Data := ExportDocumentText(Doc, JobPages(Args.Find('pages'), Doc.PageCount),
          LowerCase(Args.Get('format', 'text')));
        SaveData(Target, Data);
        Exit(TJSONObject.Create(['out', Target, 'bytes', Length(Data)]));
      end;
    'doc_export_office':
      begin
        Target := Args.Strings['path'];
        Name := LowerCase(Copy(ExtractFileExt(Target), 2, MaxInt));
        if FRenderer = nil then FRenderer := TPdfRenderClient.Create(FCancelled);
        Data := ExportOffice(Doc, FRenderer, Name, Args.Get('html_mode', 'rich'), Warnings, FCancelled);
        if Assigned(FCancelled) and FCancelled() then raise EPdf.Create('Document export cancelled');
        SaveData(Target, Data);
        List := TJSONArray.Create;
        for WarningText in Warnings do List.Add(WarningText);
        Exit(TJSONObject.Create(['path', Target, 'format', Name, 'bytes', Length(Data), 'warnings', List]));
      end;
    else raise EPdf.Create('Unknown content operation ' + Tool);
  end;
  Result := SessionSummary(S);
end;

function TPdfCommands.Artwork(const Tool: string; Args: TJSONObject): TJSONData;
var
  S: TPdfSession;
  Doc: TPdfDocument;
  Items: TArtworkList;
  Item: TArtwork;
  List, Input: TJSONArray;
  Entry: TJSONObject;
  Page, Index: Integer;
  Display, UserSpace, Transform: TPdfAffine;
  R: TPdfRect;
  X, Y, Angle, SinAngle, CosAngle: Double;
  Edit: TArtworkEdit;
  Frames: TPixelFrames;
  Data: TBytes;
  Path, Kind, Step: string;
  Names: TStringArray;
  Lease, Secondary: TPathLease;
begin
  S := Document(Args);
  Doc := S.Doc;
  Page := IntArg(Args, 'page', 1, 1, Doc.PageCount);
  Display := Doc.DisplayMatrix(Page);
  UserSpace := Invert(Display);
  if (Tool = 'page_images') or (Tool = 'image_hit') then
  begin
    Items := Doc.Artwork(Page);
    List := TJSONArray.Create;
    try
      if Tool = 'image_hit' then
      begin
        Input := Args.Arrays['point'];
        if Input.Count <> 2 then raise EPdf.Create('A point requires two coordinates');
        MapPoint(UserSpace, NumberAt(Input, 0), NumberAt(Input, 1), X, Y);
        for Item in Items do
          if InBox(Item.Visible, X, Y) then List.Add(Item.Number);
      end
      else
      begin
        Names := ArtworkResourceNames(Doc, Page, Length(Items));
        for Item in Items do
        begin
          if Item.IsForm then Kind := 'form' else Kind := 'image';
          Entry := TJSONObject.Create(['image', Item.Number, 'kind', Kind,
            'rect', JsonRect(MapBox(Display, Item.Bounds)),
            'pixels', TJSONArray.Create([Item.PixelWidth, Item.PixelHeight]), 'has_editor_crop', Item.Cropped]);
          List.Add(Entry);
          if Item.Number <= Length(Names) then Entry.Add('name', Names[Item.Number - 1]);
          if HasArea(Item.Visible) then Entry.Add('visible_rect', JsonRect(MapBox(Display, Item.Visible)))
          else Entry.Add('visible_rect');
        end;
      end;
      Exit(TJSONObject.Create(['page', Page, 'count', List.Count, 'images', List, 'generation', S.Version]));
    except
      List.Free;
      raise;
    end;
  end;
  Index := IntArg(Args, 'image', 0, 1, MaxInt);
  if Tool = 'image_save' then
  begin
    Path := ResolvePath(Args.Strings['path'], True, False, Lease, Secondary);
    try
      if DirectoryExists(Path) then raise EPdf.Create('Choose a file name for the image');
      Data := Doc.ArtworkJpeg(Page, Index);
      if Length(Data) > 0 then Kind := 'jpg'
      else
      begin
        Kind := 'png';
        Data := EncodeRaster(Doc.ArtworkPixels(Page, Index), Kind, True);
      end;
      if ExtractFileExt(Path) = '' then Path := Path + '.' + Kind;
      SaveData(Path, Data);
      Exit(TJSONObject.Create(['path', Path, 'format', Kind, 'bytes', Length(Data)]));
    finally
      Lease.Free;
      Secondary.Free;
    end;
  end;
  Doc.Require(pcModify);
  if (Args.Find('generation') <> nil) and (Args.Int64s['generation'] <> S.Version) then
    raise EPdf.Create('The document changed. Select the artwork again.');
  Edit := Default(TArtworkEdit);
  Edit.Action := Args.Strings['action'];
  case Edit.Action of
    'move', 'crop':
      begin
        R := RectArg(Args, 'rect');
        if not HasArea(R) then raise EPdf.Create('The artwork rectangle must have positive width and height');
        Edit.Placement := MapBox(UserSpace, R);
        if Edit.Action = 'move' then Step := 'Move or resize artwork' else Step := 'Crop artwork';
      end;
    'rotate', 'rotate_by', 'flip_horizontal', 'flip_vertical', 'transform':
      begin
        Transform := Affine(1, 0, 0, 1, 0, 0);
        if Edit.Action = 'transform' then
        begin
          Input := Args.Get('matrix', TJSONArray(nil));
          if (Input = nil) or (Input.Count <> 6) then raise EPdf.Create('A transform requires six numbers');
          Transform := Affine(NumberAt(Input, 0), NumberAt(Input, 1), NumberAt(Input, 2),
            NumberAt(Input, 3), NumberAt(Input, 4), NumberAt(Input, 5));
        end
        else
        begin
          Items := Doc.Artwork(Page);
          if Index > Length(Items) then raise EPdf.Create('That artwork was not found');
          Item := Items[Index - 1];
          R := Item.Visible;
          if not HasArea(R) then R := Item.Bounds;
          R := MapBox(Display, R);
          X := (R.Left + R.Right) * 0.5;
          Y := (R.Bottom + R.Top) * 0.5;
          case Edit.Action of
            'flip_horizontal': Transform.A := -1;
            'flip_vertical': Transform.D := -1;
            else
              begin
                if Edit.Action = 'rotate' then Angle := (Args.Get('quarters', Int64(1)) mod 4) * 90
                else
                begin
                  if Args.Find('degrees') = nil then raise EPdf.Create('Enter an angle in degrees');
                  Angle := Args.Floats['degrees'];
                  if IsNan(Angle) or IsInfinite(Angle) or (Abs(Angle) > 1000000) then
                    raise EPdf.Create('Angle is out of range');
                end;
                SinCos(DegToRad(Angle), SinAngle, CosAngle);
                Transform := Affine(CosAngle, SinAngle, -SinAngle, CosAngle, 0, 0);
              end;
          end;
          Transform.E := X - Transform.A * X - Transform.C * Y;
          Transform.F := Y - Transform.B * X - Transform.D * Y;
        end;
        Edit.Action := 'transform';
        Edit.Matrix := Compose(UserSpace, Compose(Transform, Display));
        Step := 'Transform artwork';
      end;
    'replace':
      begin
        Path := ResolvePath(Args.Get('path', ''), False, False, Lease, Secondary);
        try
          Data := ReadBytes(Path, 128 * 1024 * 1024, Lease <> nil);
        finally
          Lease.Free;
          Secondary.Free;
        end;
        Frames := DecodeFrames(Data);
        if Length(Frames) <> 1 then raise EPdf.Create('Choose a single image for replacement');
        Edit.Image := Frames[0];
        Step := 'Replace image';
      end;
    'delete': Step := 'Delete artwork';
    'remove_crop': Step := 'Remove artwork crop';
    'ungroup': Step := 'Ungroup artwork';
    'bring_to_front', 'send_to_back', 'bring_forward', 'send_backward': Step := 'Reorder artwork';
    else raise EPdf.Create('Unsupported artwork edit ' + Edit.Action);
  end;
  S.Change(Step, EditPageArtwork(Doc, Page, Index, Edit));
  Result := SessionSummary(S);
end;

function TPdfCommands.Organize(const Tool: string; Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Source: TPdfDocument;
  Docs: TPdfDocuments;
  InputSession: TPdfSession;
  Titles: TStringArray;
  A, Passwords, Selections, Outputs: TJSONArray;
  Data, Deleted: TBytes;
  Pages, Breaks, Replacements: TIntArray;
  SplitStarts: array of Boolean;
  I, J, N, FirstPage, Every, Modes, BeforePage, LowPage, HighPage, Candidate, BytesLimit: Integer;
  Name, Output, Pass, Dir, Subset, Orientation: string;
  Bookmark: TBookmark;
  Size: TPageSize;
  Megabytes: Double;
  WantsDelete: Boolean;
  Lease, Secondary: TPathLease;
  BeforePages: TJSONData;

  function KeepRotated(Page: Integer): Boolean;
  var
    PageSize: TPageSize;
  begin
    if (Subset = 'odd') and not Odd(Page) then Exit(False);
    if (Subset = 'even') and Odd(Page) then Exit(False);
    if Orientation = 'all' then Exit(True);
    PageSize := Session.Doc.PageSize(Page);
    if Orientation = 'landscape' then Exit(PageSize.Width > PageSize.Height);
    Result := PageSize.Width <= PageSize.Height;
  end;

begin
  Output := Args.Get('out', '');
  if Tool = 'doc_combine' then
  begin
    A := Args.Arrays['paths'];
    Passwords := nil;
    Selections := nil;
    if Args.Find('passwords') <> nil then Passwords := Args.Arrays['passwords'];
    if Args.Find('pages') <> nil then Selections := Args.Arrays['pages'];
    if (A.Count < 2) or (A.Count > 1000) then raise EPdf.Create('Supply two to 1000 document paths');
    if (Passwords <> nil) and (Passwords.Count <> A.Count) then
      raise EPdf.Create('Supply one password per input path');
    if (Selections <> nil) and (Selections.Count <> A.Count) then
      raise EPdf.Create('Supply one page selection per input path');
    SetLength(Docs, A.Count);
    SetLength(Titles, A.Count);
    try
      for I := 0 to A.Count - 1 do
      begin
        if Assigned(FCancelled) and FCancelled() then raise EPdf.Create('Combining documents was cancelled');
        Pass := '';
        if (Passwords <> nil) and (Passwords[I].JSONType <> jtNull) then
        begin
          if Passwords[I].JSONType <> jtString then raise EPdf.Create('A password must be a string');
          Pass := Passwords.Strings[I];
        end;
        if A[I].JSONType = jtString then
        begin
          Docs[I] := OpenDetached(A.Strings[I], Pass);
          Titles[I] := ExtractFileName(A.Strings[I]);
        end
        else if IsInteger(A[I]) then
        begin
          if Pass <> '' then raise EPdf.Create('Passwords apply to file paths. Unlock a session before combining it.');
          InputSession := FWorkspace.Find(IntToStr(RequireInt(A[I].AsString, 'Document number', 1, MaxInt)));
          Docs[I] := TPdfDocument.Create(InputSession.Doc.Bytes, InputSession.Doc.Password);
          Titles[I] := InputSession.Title;
        end
        else raise EPdf.Create('A source must be a file path or an open document number');
        if (Selections <> nil) and (Selections[I].JSONType <> jtNull) then
        begin
          Data := ExtractPdf(Docs[I], JobPages(Selections[I], Docs[I].PageCount));
          Source := TPdfDocument.Create(Data, Docs[I].Password);
          Docs[I].Free;
          Docs[I] := Source;
        end;
      end;
      Data := CombinePdf(Docs, Titles);
      if Assigned(FCancelled) and FCancelled() then raise EPdf.Create('Combining documents was cancelled');
      VerifyPdf(Data, '');
      if Output = '' then Exit(SessionSummary(FWorkspace.Add(Data, '', '', 'Combined.pdf')));
      SaveData(Output, Data);
      Exit(TJSONObject.Create(['out', Output]));
    finally
      for I := 0 to High(Docs) do Docs[I].Free;
    end;
  end;
  Session := Document(Args);
  N := Session.Doc.PageCount;
  if Tool = 'doc_split' then
  begin
    BeforePages := Args.Find('before');
    Modes := Ord(Args.Find('every') <> nil) + Ord(Args.Find('breaks') <> nil) +
      Ord(BeforePages <> nil) + Ord(Args.Get('bookmarks', False)) + Ord(Args.Find('max_mb') <> nil);
    if Modes <> 1 then raise EPdf.Create('Choose a page interval, custom breaks, bookmarks, or a maximum file size');
    if Args.Find('every') <> nil then
    begin
      Every := IntArg(Args, 'every', 1, 1, MaxPages);
      SetLength(Breaks, (N - 1) div Every);
      for I := 0 to High(Breaks) do Breaks[I] := (I + 1) * Every + 1;
    end
    else if Args.Get('bookmarks', False) then
    begin
      SetLength(SplitStarts, N + 1);
      for Bookmark in Session.Doc.Bookmarks do
        if (Bookmark.Parent < 0) and (Bookmark.Page > 1) and (Bookmark.Page <= N) then
          SplitStarts[Bookmark.Page] := True;
      for I := 2 to N do
        if SplitStarts[I] then
        begin
          SetLength(Breaks, Length(Breaks) + 1);
          Breaks[High(Breaks)] := I;
        end;
      if Length(Breaks) = 0 then raise EPdf.Create('No top-level bookmarks point past the first page');
    end
    else if Args.Find('max_mb') <> nil then
    begin
      Megabytes := Args.Get('max_mb', 0.0);
      if IsNan(Megabytes) or (Megabytes <= 0) or (Megabytes > 512) then
        raise EPdf.Create('Maximum split size must be between 0 and 512 MiB');
      BytesLimit := Round(Megabytes * 1024 * 1024);
      FirstPage := 1;
      while FirstPage <= N do
      begin
        LowPage := FirstPage;
        HighPage := N;
        Candidate := FirstPage - 1;
        while LowPage <= HighPage do
        begin
          J := LowPage + (HighPage - LowPage) div 2;
          Data := ExtractPdf(Session.Doc, SlicePages(FirstPage, J));
          if Length(Data) <= BytesLimit then
          begin
            Candidate := J;
            LowPage := J + 1;
          end
          else HighPage := J - 1;
        end;
        if Candidate < FirstPage then
          raise EPdf.CreateFmt('Page %d cannot fit in a file of this size', [FirstPage]);
        FirstPage := Candidate + 1;
        if FirstPage <= N then
        begin
          SetLength(Breaks, Length(Breaks) + 1);
          Breaks[High(Breaks)] := FirstPage;
          if Length(Breaks) > 999 then raise EPdf.Create('Split is limited to 1000 output files');
        end;
      end;
    end
    else
    begin
      if BeforePages = nil then BeforePages := Args.Find('breaks');
      Breaks := JobPages(BeforePages, N);
    end;
    if Length(Breaks) > 999 then raise EPdf.Create('Split is limited to 1000 output files');
    J := 1;
    for I in Breaks do
    begin
      if I <= J then raise EPdf.Create('Split breaks must increase and start on page 2 or later');
      J := I;
    end;
    Dir := ResolvePath(Args.Strings['out_dir'], True, True, Lease, Secondary);
    Outputs := nil;
    try
      if not DirectoryExists(Dir) then raise EPdf.Create('The split output directory does not exist');
      Name := ChangeFileExt(ExtractFileName(Session.Title), '');
      // Check every destination before writing any part.
      for I := 0 to Length(Breaks) do
      begin
        Output := IncludeTrailingPathDelimiter(Dir) + Name + Format('-%.3d.pdf', [I + 1]);
        if FileExists(Output) then raise EPdf.Create('A split output already exists: ' + ExtractFileName(Output));
      end;
      Outputs := TJSONArray.Create;
      FirstPage := 1;
      for I := 0 to Length(Breaks) do
      begin
        if I < Length(Breaks) then J := Breaks[I] - 1 else J := N;
        Data := ExtractPdf(Session.Doc, SlicePages(FirstPage, J));
        VerifyPdf(Data, Session.Doc.Password);
        Output := IncludeTrailingPathDelimiter(Dir) + Name + Format('-%.3d.pdf', [I + 1]);
        SaveData(Output, Data, False);
        Outputs.Add(Output);
        FirstPage := J + 1;
      end;
      Result := Outputs;
      Outputs := nil;
    finally
      Outputs.Free;
      Lease.Free;
      Secondary.Free;
    end;
    Exit;
  end;
  BeforePage := IntArg(Args, 'before', N + 1, 1, N + 1);
  if Args.Find('at') <> nil then
  begin
    if Args.Find('before') <> nil then raise EPdf.Create('Supply at or before once');
    BeforePage := IntArg(Args, 'at', N + 1, 1, N + 1);
  end;
  case Tool of
    'page_rotate':
      begin
        Subset := Args.Get('subset', 'all');
        Orientation := Args.Get('orientation', 'all');
        case Subset of 'all', 'odd', 'even': ;
          else raise EPdf.Create('Rotate subset must be all, odd, or even');
        end;
        case Orientation of 'all', 'portrait', 'landscape': ;
          else raise EPdf.Create('Rotate orientation must be all, portrait, or landscape');
        end;
        Pages := JobPages(Args.Find('pages'), N);
        J := 0;
        for I := 0 to High(Pages) do
          if KeepRotated(Pages[I]) then
          begin
            Pages[J] := Pages[I];
            Inc(J);
          end;
        SetLength(Pages, J);
        if J = 0 then raise EPdf.Create('No selected pages match the rotation filters');
        Session.Change('Rotate pages', RotatePdf(Session.Doc, Pages,
          IntArg(Args, 'degrees', 0, Low(Integer), High(Integer))));
      end;
    'page_delete':
      Session.Change('Delete pages', DeletePdf(Session.Doc, JobPages(Args.Find('pages'), N)));
    'page_reorder':
      begin
        Pages := JobPages(Args.Find('pages'), N);
        if Length(Pages) <> N then raise EPdf.Create('Reorder must include every page');
        Session.Change('Reorder pages', ReorderPdf(Session.Doc, Pages));
      end;
    'page_move':
      Session.Change('Move pages', ReorderPdf(Session.Doc, MoveSelectedOrder(N, JobPages(Args.Find('pages'), N),
        IntArg(Args, 'to', 1, 1, N + 1))));
    'page_reverse':
      Session.Change('Reverse pages', ReorderPdf(Session.Doc, ReverseSelectedOrder(N, JobPages(Args.Find('pages'), N))));
    'page_duplicate':
      begin
        Pages := JobPages(Args.Find('pages'), N);
        if Args.Find('at') = nil then
        begin
          BeforePage := 1;
          for I in Pages do BeforePage := Max(BeforePage, I + 1);
        end;
        Session.Change('Duplicate pages', InsertPdf(Session.Doc, Session.Doc, BeforePage, Pages));
      end;
    'page_insert_blank':
      begin
        Size := Session.Doc.PageSize(Min(BeforePage, N));
        Session.Change('Insert blank page', InsertBlankPdf(Session.Doc, BeforePage,
          Args.Get('width', Size.Width), Args.Get('height', Size.Height)));
      end;
    'page_insert_file':
      begin
        Source := OpenDetached(Args.Strings['path'], Args.Get('password', ''));
        try
          Session.Change('Insert pages', InsertPdf(Session.Doc, Source, BeforePage,
            JobPages(Args.Find('pages'), Source.PageCount), ChangeFileExt(ExtractFileName(Args.Strings['path']), '')));
        finally
          Source.Free;
        end;
      end;
    'page_replace':
      begin
        Pages := JobPages(Args.Find('pages'), N);
        Source := OpenDetached(Args.Strings['path'], Args.Get('password', ''));
        try
          if Args.Find('from_pages') = nil then
          begin
            if Length(Pages) > Source.PageCount then raise EPdf.Create('The source has too few replacement pages');
            Replacements := SlicePages(1, Length(Pages));
          end
          else Replacements := JobPages(Args.Find('from_pages'), Source.PageCount);
          Session.Change('Replace pages', ReplacePagesPdf(Session.Doc, Source, Pages, Replacements));
        finally
          Source.Free;
        end;
      end;
    'page_extract':
      begin
        Pages := JobPages(Args.Find('pages'), N);
        WantsDelete := Args.Get('delete', False);
        if WantsDelete then
        begin
          Deleted := DeletePdf(Session.Doc, Pages);
          VerifyPdf(Deleted, Session.Doc.Password);
        end;
        if Args.Get('separate', False) then
        begin
          if Output <> '' then raise EPdf.Create('Separate pages need an output directory');
          if Length(Pages) > 1000 then raise EPdf.Create('Separate extraction is limited to 1000 files');
          Dir := ResolvePath(Args.Strings['out_dir'], True, True, Lease, Secondary);
          Outputs := nil;
          try
            Name := IncludeTrailingPathDelimiter(Dir) + ChangeFileExt(Session.Title, '');
            for I in Pages do
              if FileExists(Name + Format('-page%d.pdf', [I])) then
                raise EPdf.CreateFmt('An extracted file for page %d already exists', [I]);
            Outputs := TJSONArray.Create;
            for I in Pages do
            begin
              Data := ExtractPdf(Session.Doc, TIntArray.Create(I));
              VerifyPdf(Data, Session.Doc.Password);
              Output := Name + Format('-page%d.pdf', [I]);
              SaveData(Output, Data, False);
              Outputs.Add(Output);
            end;
            if WantsDelete then Session.Change('Extract and delete pages', Deleted);
            Result := TJSONObject.Create(['outputs', Outputs]);
            Outputs := nil;
          finally
            Outputs.Free;
            Lease.Free;
            Secondary.Free;
          end;
          Exit;
        end;
        Data := ExtractPdf(Session.Doc, Pages);
        VerifyPdf(Data, Session.Doc.Password);
        if Output = '' then
        begin
          if WantsDelete then Session.Change('Extract and delete pages', Deleted);
          Session := FWorkspace.Add(Data, Session.Doc.Password, '', 'Extracted.pdf');
        end
        else
        begin
          SaveData(Output, Data);
          if WantsDelete then Session.Change('Extract and delete pages', Deleted);
          Exit(TJSONObject.Create(['out', Output]));
        end;
      end;
    else raise EPdf.Create('Unknown page operation ' + Tool);
  end;
  Result := SessionSummary(Session);
end;

function CommentStrokes(Doc: TPdfDocument; Page: Integer; Args: TJSONObject): TPdfStrokes;
var
  Paths, Pairs, Pair: TJSONArray;
  I, J, Count: Integer;
  FromDisplay: Boolean;
  Transform: TPdfAffine;
  X, Y: Double;
begin
  Result := nil;
  Paths := nil;
  FromDisplay := Args.Find('strokes') <> nil;
  if FromDisplay then
  begin
    if Args.Find('points') <> nil then raise EPdf.Create('Supply either points or strokes');
    Paths := Args.Arrays['strokes'];
    if Paths.Count > 50000 then raise EPdf.Create('Too many ink strokes');
    Transform := Invert(Doc.DisplayMatrix(Page));
    SetLength(Result, Paths.Count);
  end
  else if Args.Find('points') <> nil then SetLength(Result, 1)
  else Exit;
  Count := 0;
  for I := 0 to High(Result) do
  begin
    if FromDisplay then
    begin
      if Paths[I].JSONType <> jtArray then raise EPdf.Create('Each stroke must be a sequence of points');
      Pairs := Paths.Arrays[I];
    end
    else Pairs := Args.Arrays['points'];
    Inc(Count, Pairs.Count);
    if Count > 50000 then raise EPdf.Create('Ink stroke has too many points');
    SetLength(Result[I], Pairs.Count);
    for J := 0 to Pairs.Count - 1 do
    begin
      if Pairs[J].JSONType <> jtArray then raise EPdf.Create('Ink points are coordinate pairs');
      Pair := Pairs.Arrays[J];
      if Pair.Count <> 2 then raise EPdf.Create('Ink points are coordinate pairs');
      X := NumberAt(Pair, 0);
      Y := NumberAt(Pair, 1);
      if FromDisplay then MapPoint(Transform, X, Y, Result[I][J].X, Result[I][J].Y)
      else
      begin
        Result[I][J].X := X;
        Result[I][J].Y := Y;
      end;
    end;
  end;
end;

function TPdfCommands.Review(const Tool: string; Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  P, I: Integer;
  Id, Color, Markup, Query, Author, Status: string;
  C: TPdfComment;
  Rows: TPdfComments;
  A, Entry: TJSONArray;
  Box: TPdfRect;
  PageBox: TPdfRect;
  Quads: TPdfRects;
  Matches: TTextMatches;
  Ink: TPdfStrokes;
  Style: TCommentStyle;
  LabelText: string;
begin
  Session := Document(Args);
  P := IntArg(Args, 'page', 1, 1, Session.Doc.PageCount);
  Id := Args.Get('id', '');
  case Tool of
    'comment_list':
      begin
        if Args.Get('all', False) then
        begin
          if Args.Find('page') <> nil then raise EPdf.Create('Choose a page or list the whole document');
          Rows := ReadDocumentComments(Session.Doc.Bytes, Session.Doc.Password, nil, Args.Get('include_history', False));
        end
        else Rows := PdfComments(Session.Doc, P, Args.Get('include_history', False));
        Query := Trim(Args.Get('query', ''));
        Author := Args.Get('author', '');
        Markup := Args.Get('type', '');
        Status := Args.Get('status', '');
        A := TJSONArray.Create;
        try
          for C in Rows do
          begin
            if (Author <> '') and not SameText(Author, C.Author) then Continue;
            if (Markup <> '') and not SameText(Markup, C.Kind) then Continue;
            if (Status <> '') and not SameText(Status, C.ReviewState) then Continue;
            if (Args.Find('marked') <> nil) and (Args.Booleans['marked'] <> C.Marked) then Continue;
            if (Query <> '') and not ContainsText(C.Contents, Query) and not ContainsText(C.Author, Query) and
              not ContainsText(C.Subject, Query) then Continue;
            A.Add(TJSONObject.Create(['id', C.Id, 'parent', C.Parent, 'type', C.Kind, 'page', C.Page,
              'index', C.Index, 'contents', C.Contents, 'author', C.Author, 'modified', C.Modified,
              'subject', C.Subject, 'intent', C.Intent, 'color', C.Color, 'state', C.State, 'state_model', C.StateModel, 'status', C.ReviewState,
              'status_author', C.ReviewAuthor, 'marked', C.Marked, 'locked', (C.Flags and 128) <> 0,
              'rect', JsonRect(C.Box)]));
          end;
          Exit(A);
        except
          A.Free;
          raise;
        end;
      end;
    'comment_edit':
      Session.Change('Edit comment', EditCommentPdf(Session.Doc, P, Id, Args.Strings['contents']));
    'comment_delete':
      Session.Change('Delete comment', RemoveCommentPdf(Session.Doc, P, Id));
    'comment_set_status':
      Session.Change('Set comment status', SetCommentReviewState(Session.Doc, P, Id, Args.Get('author', ''),
        Args.Strings['status'], False));
    'comment_mark':
      begin
        if Args.Booleans['marked'] then Status := 'marked' else Status := 'unmarked';
        Session.Change('Set comment checkmark', SetCommentReviewState(Session.Doc, P, Id, Args.Get('author', ''),
          Status, True));
      end;
    'comment_lock':
      Session.Change('Set comment lock', SetCommentLock(Session.Doc, P, Id, Args.Booleans['locked']));
    'comment_add':
      begin
        PageBox := Session.Doc.PageBounds(P);
        Box.Left := PageBox.Left + 18;
        Box.Right := Box.Left + 24;
        Box.Top := PageBox.Top - 18;
        Box.Bottom := Box.Top - 24;
        if Args.Find('rect') <> nil then
        begin
          A := Args.Arrays['rect'];
          if A.Count <> 4 then raise EPdf.Create('A rectangle requires four coordinates');
          Box.Left := NumberAt(A, 0);
          Box.Bottom := NumberAt(A, 1);
          Box.Right := NumberAt(A, 2);
          Box.Top := NumberAt(A, 3);
        end;
        Markup := LowerCase(Args.Get('type', 'note'));
        Ink := CommentStrokes(Session.Doc, P, Args);
        Query := Args.Get('find', '');
        Quads := nil;
        if Args.Find('quads') <> nil then
        begin
          A := Args.Arrays['quads'];
          if A.Count > 4096 then raise EPdf.Create('Too many markup rectangles');
          SetLength(Quads, A.Count);
          for I := 0 to A.Count - 1 do
          begin
            if A[I].JSONType <> jtArray then raise EPdf.Create('Markup requires four coordinates per rectangle');
            Entry := A.Arrays[I];
            if Entry.Count <> 4 then raise EPdf.Create('Markup requires four coordinates per rectangle');
            Quads[I].Left := NumberAt(Entry, 0);
            Quads[I].Bottom := NumberAt(Entry, 1);
            Quads[I].Right := NumberAt(Entry, 2);
            Quads[I].Top := NumberAt(Entry, 3);
          end;
        end;
        if Query <> '' then
        begin
          Session.Doc.Require(pcCopy);
          Matches := Session.Doc.SearchPage(P, Query, 1);
          if Length(Matches) = 0 then raise EPdf.Create('The quoted text was not found on this page');
          Quads := Matches[0].Rects;
        end;
        Color := '#FFCA35';
        Style.Opacity := 1.0;
        Style.Stroke := 1.5;
        LabelText := 'Add comment';
        if Markup = 'freehand_highlight' then
        begin
          Color := '#FFF000';
          Style.Opacity := 0.35;
          Style.Stroke := 14.0;
          LabelText := 'Add freehand highlight';
        end;
        Color := Args.Get('color', Color);
        if (Length(Color) <> 7) or (Color[1] <> '#') or
          not TryStrToInt('$' + Copy(Color, 2, 6), I) then raise EPdf.Create('Color must be #RRGGBB');
        Style.Color := I;
        Style.Opacity := Args.Get('opacity', Style.Opacity);
        if (Args.Find('stroke') <> nil) and (Args.Find('width') <> nil) then
          raise EPdf.Create('Supply either stroke or width');
        Style.Stroke := Args.Get('width', Args.Get('stroke', Style.Stroke));
        Session.Change(LabelText, AddCommentPdf(Session.Doc, P, Markup, Args.Get('contents', ''),
          Args.Get('author', ''), Args.Get('reply_to', ''), Box, Quads, Ink, Style));
      end;
    else raise EPdf.Create('Unknown comment operation ' + Tool);
  end;
  Result := SessionSummary(Session);
end;

function TPdfCommands.Redact(const Tool: string; Args: TJSONObject): TJSONData;
const
  MarkLimit = 10000;
var
  Session: TPdfSession;
  Doc: TPdfDocument;
  Marks: TRedactionMarks;
  Mark: TRedactionMark;
  Buffer: TBytes;
  Info: TJSONObject;
  List: TJSONArray;
  ArgsWords: TJSONData;
  Pages: TIntArray;
  Page, Count, Sources, I, PageNo: Integer;
  Raster: Boolean;
  Phrase, Path, Pattern, Expression: string;
  Fill: LongWord;
  Match: TTextMatch;
  R, CandidateBox: TPdfRect;
  Phrases: TStringArray;
  Search: TRedactionSearch;

  procedure AddMark(PageIndex: Integer; const Box: TPdfRect);
  begin
    if Count >= MarkLimit then raise EPdf.Create('The request exceeds the redaction mark limit');
    if Count = Length(Marks) then SetLength(Marks, Math.Max(32, 2 * Count));
    Marks[Count].Page := PageIndex;
    Marks[Count].Box := Box;
    Marks[Count].Fill := Fill;
    Inc(Count);
  end;

begin
  Session := Document(Args);
  Doc := Session.Doc;
  if Tool = 'redact_list' then
  begin
    Marks := ListRedactions(Doc);
    List := TJSONArray.Create;
    try
      for Mark in Marks do List.Add(TJSONObject.Create(['page', Mark.Page, 'fill', '#' + IntToHex(Mark.Fill, 6),
        'rect', JsonRect(MapBox(Doc.DisplayMatrix(Mark.Page), Mark.Box))]));
      Exit(TJSONObject.Create(['count', List.Count, 'marks', List]));
    except
      List.Free;
      raise;
    end;
  end;
  if Tool = 'redact_clear' then
  begin
    Buffer := ClearRedactions(Doc, Count);
    Session.Change('Clear redaction marks', Buffer);
    Info := SessionSummary(Session);
    Info.Add('cleared', Count);
    Exit(Info);
  end;
  if Tool = 'redact_apply' then
  begin
    Path := Args.Get('path', '');
    Raster := Args.Booleans['raster'];
    if Raster then
    begin
      if Args.Find('pages') <> nil then raise EPdf.Create('Image-only export applies the marks on every page');
      if FRenderer = nil then FRenderer := TPdfRenderClient.Create(FCancelled);
      Buffer := RedactedRasterCopy(Doc, FRenderer, IntArg(Args, 'dpi', 150, 72, 300));
    end
    else
    begin
      if Path = '' then raise EPdf.Create('Choose a new output path for the redacted copy');
      if Args.Find('dpi') <> nil then raise EPdf.Create('Resolution applies to image-only export');
      Pages := JobPages(Args.Find('pages'), Doc.PageCount);
      Buffer := RedactedDocumentCopy(Doc, Pages, FCancelled);
    end;
    if Assigned(FCancelled) and FCancelled() then raise EPdf.Create('Redaction export cancelled');
    if Path = '' then Session.Change('Apply redactions to image-only PDF', Buffer)
    else SaveData(Path, Buffer, Raster);
    Info := SessionSummary(Session);
    Info.Add('raster', Raster);
    Info.Add('bytes', Length(Buffer));
    if Path <> '' then Info.Strings['path'] := Path;
    Exit(Info);
  end;
  Doc.Require(pcComment);
  Page := IntArg(Args, 'page', 0, 1, Doc.PageCount);
  if (Page > 0) and (Args.Find('pages') <> nil) then
    raise EPdf.Create('Choose one page or a page range');
  if Page > 0 then Pages := TIntArray.Create(Page)
  else Pages := JobPages(Args.Find('pages'), Doc.PageCount);
  ArgsWords := Args.Find('words');
  Sources := Ord(Args.Find('rect') <> nil) + Ord(Args.Find('find') <> nil) + Ord(ArgsWords <> nil) +
    Ord(Args.Get('whole_pages', False)) + Ord(Args.Find('pattern') <> nil) + Ord(Args.Find('regex') <> nil);
  if Sources <> 1 then raise EPdf.Create('Choose a rectangle, whole pages, text, or one pattern to mark');
  if (Args.Find('validate') <> nil) and (Args.Find('regex') = nil) then
    raise EPdf.Create('Checksum validation applies to a custom regular expression');
  Fill := ColorArg(Args, 'fill', '#000000');
  Marks := nil;
  Count := 0;
  if Args.Find('rect') <> nil then
  begin
    if Page = 0 then raise EPdf.Create('A rectangle needs one page number');
    R := RectArg(Args, 'rect');
    if not HasArea(R) then raise EPdf.Create('Enter a redaction rectangle with positive width and height');
    AddMark(Page, MapBox(Invert(Doc.DisplayMatrix(Page)), R));
  end
  else if Args.Get('whole_pages', False) then
    for PageNo in Pages do AddMark(PageNo, Doc.PageBounds(PageNo))
  else if (Args.Find('pattern') <> nil) or (Args.Find('regex') <> nil) then
  begin
    Pattern := Args.Get('pattern', '');
    Expression := Args.Get('regex', '');
    Search := TRedactionSearch.Create(Pattern, Expression, Args.Get('validate', ''));
    try
      for PageNo in Pages do
      begin
        if Assigned(FCancelled) and FCancelled() then raise EPdf.Create('Pattern search cancelled');
        R := Doc.PageBounds(PageNo);
        for Match in Search.Find(Doc, PageNo, MarkLimit - Count) do
          for CandidateBox in Match.Rects do
            if HasArea(IntersectBox(CandidateBox, R)) then AddMark(PageNo, CandidateBox);
      end;
    finally
      Search.Free;
    end;
  end
  else
  begin
    if ArgsWords <> nil then
    begin
      if (ArgsWords.Count < 1) or (ArgsWords.Count > 1000) then raise EPdf.Create('Supply up to 1000 search phrases');
      SetLength(Phrases, ArgsWords.Count);
      for I := 0 to ArgsWords.Count - 1 do
      begin
        if ArgsWords.Items[I].JSONType <> jtString then raise EPdf.Create('Search phrases must be text');
        Phrases[I] := ArgsWords.Items[I].AsString;
      end;
    end
    else Phrases := TStringArray.Create(Args.Strings['find']);
    if Int64(Length(Phrases)) * Length(Pages) > 100000 then raise EPdf.Create('The search exceeds the page and phrase limit');
    for Phrase in Phrases do
    begin
      if (Trim(Phrase) = '') or (Length(Phrase) > 8192) then raise EPdf.Create('A redaction phrase is empty or too long');
      for PageNo in Pages do
        for Match in Doc.SearchPage(PageNo, Phrase, MarkLimit, Args.Get('case_sensitive', False),
          Args.Get('whole_words', False)) do
          for R in Match.Rects do
            if HasArea(IntersectBox(R, Doc.PageBounds(PageNo))) then AddMark(PageNo, R);
    end;
  end;
  SetLength(Marks, Count);
  Session.Change('Mark for redaction', MarkRedactions(Doc, Marks, Args.Get('author', '')));
  Info := SessionSummary(Session);
  Info.Add('marked', Count);
  Result := Info;
end;

procedure TPdfCommands.CommitOcr(Session: TPdfSession; const Pages: TOcrPages);
begin
  Session.Change('Recognize text', OcrPdf(Session.Doc, Pages));
end;

procedure TPdfCommands.ExportEditableOcr(Session: TPdfSession; const Pages: TOcrPages; const Destination: string);
var
  Data: TBytes;
begin
  if not SameText(ExtractFileExt(Destination), '.pdf') then raise EPdf.Create('Choose a PDF output file');
  Data := EditableOcrPdf(Session.Doc, Pages);
  VerifyPdf(Data, '');
  SaveData(Destination, Data, False);
end;

function ReadOcrOptions(Args: TJSONObject): TOcrOptions;
begin
  Result := DefaultOcrOptions;
  Result.Language := Args.Get('language', Result.Language);
  Result.AutoRotate := Args.Get('auto_rotate', False);
  Result.Deskew := Args.Get('deskew', False);
  Result.Denoise := Args.Get('denoise', False);
  Result.Binarize := Args.Get('binarize', False);
  Result.AllowExistingText := Args.Get('allow_existing_text', False) or
    Args.Get('force_ocr', False) or not Args.Get('skip_text_pages', True);
  Result.SkipTextFiles := Args.Get('skip_text_files', False) and not Args.Get('force_ocr', False);
end;

function TPdfCommands.OcrWords(Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Doc: TPdfDocument;
  Options: TOcrOptions;
  Engine: TOcrEngine;
  Indices: TIntArray;
  Pages: TOcrPages;
  Word: TOcrWord;
  Region, Bounds: TPdfRect;
  Display: TPdfAffine;
  Rows, Words: TJSONArray;
  Reply, Row: TJSONObject;
  ChosenEngine, Strategy, Band: string;
  I, Page, Revision, WordCount, Suspects: Integer;
  Confidence, Sum: Double;
  Retain, HasRegion, Suspect: Boolean;
begin
  Session := Document(Args);
  Doc := Session.Doc;
  Doc.Require(pcCopy);
  Revision := Session.Version;
  Retain := Args.Get('retain_review', False);
  if Retain then
  begin
    if FOcrReviews = nil then FOcrReviews := TOcrReviewStore.Create(FWorkspace);
    FOcrReviews.CheckCapacity(Session);
  end;
  Indices := JobPages(Args.Find('pages'), Doc.PageCount);
  if Length(Indices) > 1000 then raise EPdf.Create('An OCR job is limited to 1000 pages');
  HasRegion := Args.Find('region') <> nil;
  Region := Default(TPdfRect);
  if HasRegion then
  begin
    if Length(Indices) <> 1 then raise EPdf.Create('Region reads one page. Specify that page in pages.');
    Region := RectArg(Args, 'region');
    if not HasArea(Region) then raise EPdf.Create('OCR region must have positive width and height');
    Region := MapBox(Invert(Doc.DisplayMatrix(Indices[0])), Region);
  end;
  ChosenEngine := LowerCase(Trim(Args.Get('engine', 'tesseract')));
  if (ChosenEngine <> 'tesseract') and (ChosenEngine <> 'auto') then
    raise EPdf.Create('Choose tesseract or auto for OCR in this build');
  Strategy := LowerCase(Trim(Args.Get('strategy', 'primary')));
  if (Strategy <> 'primary') and (Strategy <> 'confidence') and (Strategy <> 'rover') then
    raise EPdf.Create('Choose primary, confidence, or rover OCR strategy');
  Options := ReadOcrOptions(Args);
  case Options.Language of
    'en': Options.Language := 'eng';
    'ja': Options.Language := 'jpn';
    'vi': Options.Language := 'vie';
  end;
  Options.DPI := Round(EnsureRange(Args.Get('dpi', 300.0), 72.0, 600.0));
  Engine := TOcrEngine.Create(Options);
  Reply := nil;
  try
    Reply := TJSONObject.Create;
    Rows := TJSONArray.Create;
    Reply.Add('pages', Rows);
    WordCount := 0;
    Suspects := 0;
    SetLength(Pages, Length(Indices));
    for I := 0 to High(Indices) do
    begin
      Page := Indices[I];
      if HasRegion then Pages[I] := Engine.Recognize(Doc, Page, Region, True)
      else Pages[I] := Engine.RecognizeOrSkip(Doc, Page);
      Words := TJSONArray.Create;
      Row := TJSONObject.Create(['page', Page, 'words', Words, 'already_on_page', Pages[I].ExistingWords]);
      Rows.Add(Row);
      if Pages[I].SkipReason <> '' then
      begin
        Row.Add('skipped', Pages[I].SkipReason);
        if Pages[I].ReadFailed then Row.Add('read_failed', True);
        Row.Add('mean_confidence', TJSONNull.Create);
        Continue;
      end;
      Display := Doc.DisplayMatrix(Page);
      Sum := 0;
      for Word in Pages[I].Words do
      begin
        if Length(Word.Value) > MaxOcrCorrectionWordBytes then raise EPdf.Create('An OCR word exceeds 4,096 UTF-8 bytes');
        Inc(WordCount);
        if WordCount > MaxOcrReviewWords then raise EPdf.Create('An OCR review is limited to 65,536 words');
        Confidence := EnsureRange(Word.Confidence, 0.0, 100.0);
        Sum := Sum + Confidence;
        Suspect := Confidence < 70;
        if Confidence >= 90 then Band := 'high'
        else if not Suspect then Band := 'medium'
        else Band := 'low';
        if Suspect then Inc(Suspects);
        Bounds := MapBox(Display, Word.Box);
        Words.Add(TJSONObject.Create(['text', Word.Value,
          'box', TJSONArray.Create([Bounds.Left, Bounds.Bottom, Bounds.Right - Bounds.Left, Bounds.Top - Bounds.Bottom]),
          'confidence', Round(Confidence * 10) / 10, 'band', Band, 'suspect', Suspect, 'source', 'tesseract']));
      end;
      if Words.Count = 0 then Row.Add('mean_confidence', TJSONNull.Create)
      else Row.Add('mean_confidence', Round((Sum / Words.Count) * 10) / 10);
    end;
    Reply.Add('words', WordCount);
    Reply.Add('suspects', Suspects);
    if Retain then Reply.Add('review', FOcrReviews.Retain(Session, Revision, Pages));
    Result := Reply;
    Reply := nil;
  finally
    Reply.Free;
    Engine.Free;
  end;
end;

function TPdfCommands.ApplyOcrReview(Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Handle: Int64;
  Corrections: TOcrCorrections;
  Entries: TJSONArray;
  Entry: TJSONObject;
  Page, Word, Value: TJSONData;
  Pages: TOcrPages;
  Mode, Destination: string;
  WordCount, I: Integer;
begin
  Session := Document(Args);
  Handle := Args.Int64s['review'];
  if (FOcrReviews = nil) or (Handle <= 0) then
    raise EPdf.Create('Unknown OCR review for this document. Call ocr_words with retain_review.');
  if Args.Get('discard', False) then
  begin
    if Args.Find('corrections') <> nil then raise EPdf.Create('Discard cannot include OCR corrections');
    FOcrReviews.Discard(Session, Handle);
    Exit(TJSONObject.Create(['discarded', Handle]));
  end;
  Mode := Args.Get('output_mode', 'searchable');
  Destination := Args.Get('out', '');
  if Mode = 'editable' then
  begin
    if Destination = '' then raise EPdf.Create('Editable OCR requires an output file');
  end
  else if Mode = 'searchable' then
  begin
    if Args.Find('out') <> nil then raise EPdf.Create('Use doc_save after applying searchable OCR');
  end
  else raise EPdf.Create('Choose searchable or editable OCR output');
  Corrections := nil;
  if Args.Find('corrections') <> nil then
  begin
    Entries := Args.Arrays['corrections'];
    if Entries.Count > MaxOcrReviewWords then raise EPdf.Create('At most 65,536 OCR corrections are allowed');
    SetLength(Corrections, Entries.Count);
    for I := 0 to Entries.Count - 1 do
    begin
      if Entries[I].JSONType <> jtObject then raise EPdf.Create('Each OCR correction requires page, word and text');
      Entry := Entries.Objects[I];
      Page := Entry.Find('page');
      Word := Entry.Find('word');
      Value := Entry.Find('text');
      if (Entry.Count <> 3) or (Page = nil) or (Word = nil) or (Value = nil) or
        (not IsInteger(Page)) or (not IsInteger(Word)) or (Value.JSONType <> jtString) then
        raise EPdf.Create('Each OCR correction requires integer page and word positions and a text string');
      Corrections[I].Page := RequireInt(Page.AsString, 'page', 1, Session.Doc.PageCount);
      Corrections[I].WordIndex := RequireInt(Word.AsString, 'word', 1, MaxOcrReviewWords);
      Corrections[I].Text := Value.AsString;
    end;
  end;
  Pages := FOcrReviews.Correct(Session, Handle, Corrections, WordCount);
  if Mode = 'editable' then
  begin
    ExportEditableOcr(Session, Pages, Destination);
    Result := TJSONObject.Create(['out', Destination, 'words', WordCount, 'review', Handle]);
  end
  else
  begin
    CommitOcr(Session, Pages);
    Result := TJSONObject.Create(['applied', WordCount, 'review', Handle]);
  end;
  FOcrReviews.Discard(Session, Handle);
end;

function TPdfCommands.Ocr(const Tool: string; Args: TJSONObject): TJSONData;
var
  Options: TOcrOptions;
  Engine: TOcrEngine;
  Session: TPdfSession;
  Indices: TIntArray;
  Pages: TOcrPages;
  Row: TJSONObject;
  Results, Words: TJSONArray;
  Paths, Dictionary: TStringList;
  Entry: TJSONData;
  WordEntry: TOcrWord;
  PageEntry: TOcrPage;
  Doc: TPdfDocument;
  Data: TBytes;
  I, J, FileIndex: Integer;
  Lang, Folder, OutDir, Name, Target, Mode, Value: string;
  FolderLease, FolderBase, OutLease, OutBase: TPathLease;
  Search: TSearchRec;

  function SkippedPages(const Completed: TOcrPages): TJSONArray;
  var
    Entry: TOcrPage;
  begin
    Result := TJSONArray.Create;
    for Entry in Completed do
      if Entry.SkipReason <> '' then
        Result.Add(TJSONObject.Create(['page', Entry.Page, 'reason', Entry.SkipReason,
          'read_failed', Entry.ReadFailed]));
  end;

  function Recognize(Doc: TPdfDocument; const Indices: TIntArray): TOcrPages;
  var
    I, WordCount: Integer;
  begin
    if (Mode = 'searchable') and not Args.Get('verify_only', False) then Doc.Require(pcModify)
    else Doc.Require(pcCopy);
    Result := nil;
    if Length(Indices) > 1000 then raise EPdf.Create('An OCR job is limited to 1000 pages');
    SetLength(Result, Length(Indices));
    WordCount := 0;
    for I := 0 to High(Indices) do
    begin
      Result[I] := Engine.RecognizeOrSkip(Doc, Indices[I]);
      Inc(WordCount, Length(Result[I].Words));
      if WordCount > 400000 then raise EPdf.Create('An OCR job exceeded its word limit');
    end;
  end;

begin
  if Tool = 'ocr_languages' then
  begin
    Results := TJSONArray.Create;
    for Lang in AvailableOcrLanguages do Results.Add(Lang);
    Exit(Results);
  end;
  Mode := LowerCase(Trim(Args.Get('output', 'searchable')));
  if (Mode = 'editable-text') or (Mode = 'editable_text') then Mode := 'editable';
  if (Mode <> 'searchable') and (Mode <> 'editable') then raise EPdf.Create('Choose searchable or editable OCR output');
  Target := Args.Get('out', '');
  if Mode = 'editable' then
  begin
    if (Target = '') or Args.Get('verify_only', False) then
      raise EPdf.Create('Editable OCR output requires an output file');
    if not SameText(ExtractFileExt(Target), '.pdf') then raise EPdf.Create('Choose a PDF output file');
  end
  else if Target <> '' then raise EPdf.Create('Use doc_save after applying searchable OCR');
  Options := ReadOcrOptions(Args);
  Options.DPI := IntArg(Args, 'dpi', Options.DPI, 72, 600);
  Engine := nil;
  try
    if Tool = 'ocr_recognize' then
    begin
      Session := Document(Args);
      Indices := JobPages(Args.Find('pages'), Session.Doc.PageCount);
      Engine := TOcrEngine.Create(Options);
      Pages := Recognize(Session.Doc, Indices);
      if Mode = 'editable' then
      begin
        ExportEditableOcr(Session, Pages, Target);
        Exit(TJSONObject.Create(['out', Target, 'pages', Session.Doc.PageCount, 'output', Mode,
          'ocr_skipped', SkippedPages(Pages)]));
      end;
      if not Args.Get('verify_only', False) then
      begin
        CommitOcr(Session, Pages);
        Row := SessionSummary(Session);
        I := 0;
        for PageEntry in Pages do Inc(I, Length(PageEntry.Words));
        Row.Add('words', I);
        Row.Add('ocr_skipped', SkippedPages(Pages));
        Exit(Row);
      end;
      Dictionary := TStringList.Create;
      Results := nil;
      try
        Dictionary.Sorted := True;
        Dictionary.CaseSensitive := True;
        Dictionary.Duplicates := dupIgnore;
        if Args.Find('dictionary') <> nil then
        begin
          if Args.Arrays['dictionary'].Count > 3000 then raise EPdf.Create('The OCR dictionary exceeds 3000 words');
          for J := 0 to Args.Arrays['dictionary'].Count - 1 do
          begin
            Entry := Args.Arrays['dictionary'][J];
            if (Entry.JSONType <> jtString) or (Length(Entry.AsString) > 512) or (Pos(#0, Entry.AsString) > 0) then
              raise EPdf.Create('Each OCR dictionary word must be text up to 512 bytes');
            Value := OcrDictionaryKey(Entry.AsString);
            if Value <> '' then Dictionary.Add(Value);
          end;
        end;
        Results := TJSONArray.Create;
        for PageEntry in Pages do
        begin
          Words := TJSONArray.Create;
          Row := TJSONObject.Create(['page', PageEntry.Page, 'words', Words, 'already_on_page', PageEntry.ExistingWords]);
          Results.Add(Row);
          if PageEntry.SkipReason <> '' then Row.Add('skipped', PageEntry.SkipReason);
          if PageEntry.ReadFailed then Row.Add('read_failed', True);
          for WordEntry in PageEntry.Words do Words.Add(TJSONObject.Create([
            'text', WordEntry.Value, 'confidence', WordEntry.Confidence,
            'rect', JsonRect(WordEntry.Box), 'line_start', WordEntry.LineStart,
            'suspect', (WordEntry.Confidence < 80) and (Dictionary.IndexOf(OcrDictionaryKey(WordEntry.Value)) < 0)]));
        end;
        Result := Results;
        Results := nil;
      finally
        Dictionary.Free;
        Results.Free;
      end;
      Exit;
    end;
    Folder := ResolvePath(Args.Strings['folder'], False, True, FolderLease, FolderBase);
    OutLease := nil;
    OutBase := nil;
    Paths := nil;
    Results := nil;
    try
      OutDir := ResolvePath(Args.Strings['out_dir'], True, True, OutLease, OutBase);
      if not DirectoryExists(Folder) or not DirectoryExists(OutDir) then
        raise EPdf.Create('Both OCR folders must exist');
      if SamePath(Folder, OutDir) then raise EPdf.Create('Choose a different OCR output folder');
      Paths := TStringList.Create;
      Paths.Sorted := True;
      if FindFirst(IncludeTrailingPathDelimiter(Folder) + '*.pdf', faAnyFile, Search) = 0 then
      try
        repeat
          if (Search.Attr and faDirectory) = 0 then Paths.Add(Search.Name);
          if Paths.Count > 1000 then raise EPdf.Create('An OCR batch is limited to 1000 files');
        until FindNext(Search) <> 0;
      finally
        FindClose(Search);
      end;
      if Paths.Count = 0 then raise EPdf.Create('The input folder contains no PDF files');
      for Name in Paths do
      begin
        Target := IncludeTrailingPathDelimiter(OutDir) + ChangeFileExt(Name, '-searchable.pdf');
        if FileExists(Target) or DirectoryExists(Target) then
          raise EPdf.Create('The OCR output already exists: ' + ExtractFileName(Target) +
            '. Choose a different output folder.');
      end;
      Engine := TOcrEngine.Create(Options);
      Results := TJSONArray.Create;
      for FileIndex := 0 to Paths.Count - 1 do
      begin
        if Assigned(FOcrBatchStopRequested) and FOcrBatchStopRequested(FileIndex, Paths.Count) then Break;
        Name := Paths[FileIndex];
        Row := TJSONObject.Create(['file', Name]);
        Results.Add(Row);
        Doc := nil;
        try
          try
            Target := IncludeTrailingPathDelimiter(OutDir) + ChangeFileExt(Name, '-searchable.pdf');
            Doc := OpenDetached(IncludeTrailingPathDelimiter(Folder) + Name, '');
            if Options.SkipTextFiles then
            begin
              Doc.Require(pcModify);
              if Doc.PageCount > 1000 then raise EPdf.Create('An OCR job is limited to 1000 pages');
              if OcrDocumentHasText(Doc) then
              begin
                Row.Add('skipped', 'the file already contains text');
                Continue;
              end;
            end;
            Pages := Recognize(Doc, AllPages(Doc.PageCount));
            Row.Add('ocr_skipped', SkippedPages(Pages));
            I := 0;
            for PageEntry in Pages do
              if Length(PageEntry.Words) > 0 then
              begin
                Pages[I] := PageEntry;
                Inc(I);
              end;
            SetLength(Pages, I);
            if I = 0 then raise EPdf.Create('No scanned pages with recognized text');
            Data := OcrPdf(Doc, Pages);
            VerifyPdf(Data, Doc.Password);
            SaveData(Target, Data, False);
            Row.Add('out', Target);
            Row.Add('ok', True);
          except
            on E: Exception do
            begin
              Row.Add('ok', False);
              Row.Add('error', E.Message);
            end;
          end;
        finally
          Doc.Free;
        end;
      end;
      Result := Results;
      Results := nil;
    finally
      Results.Free;
      Paths.Free;
      OutBase.Free;
      OutLease.Free;
      FolderBase.Free;
      FolderLease.Free;
    end;
  finally
    Engine.Free;
  end;
end;

function TPdfCommands.EnhanceScan(Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Report: TScanCleanReport;
  Options: TScanCleanOptions;
  Skipped: TScanSkipped;
  Info: TJSONObject;
  Rows: TJSONArray;
  Value: TJSONData;
  Pages: TIntArray;
  Data: TBytes;

  function Numbered(const Items: TIntArray): TJSONArray;
  var
    Page: Integer;
  begin
    Result := TJSONArray.Create;
    for Page in Items do Result.Add(Page);
  end;

begin
  Session := Document(Args);
  Options.Level := IntArg(Args, 'level', 50, 0, 100);
  Options.EdgeShadows := Args.Get('edge_shadows', Options.Level > 0);
  Options.Despeckle := Args.Get('despeckle', Options.Level >= 60);
  Value := Args.Find('pages');
  Pages := nil;
  if Value <> nil then Pages := JobPages(Value, Session.Doc.PageCount);
  Data := CleanScannedPages(Session.Doc, Pages, Options, FCancelled, Report);
  if Length(Data) > 0 then Session.Change('Enhance scanned file', Data);
  Info := SessionSummary(Session);
  try
    Info.Add('pages_cleaned', Numbered(Report.Pages));
    Info.Add('images', Report.Images);
    Info.Add('not_scanned', Numbered(Report.NotScanned));
    Rows := TJSONArray.Create;
    Info.Add('skipped', Rows);
    for Skipped in Report.Skipped do
      Rows.Add(TJSONObject.Create(['pages', Numbered(Skipped.Pages), 'name', Skipped.Name,
        'reason', Skipped.Reason]));
    Result := Info;
    Info := nil;
  finally
    Info.Free;
  end;
end;

function TPdfCommands.EnhanceCamera(Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  Corners: TCameraQuad;
  Point: TCameraPoint;
  Given, Used: TJSONArray;
  I, Page, Level: Integer;
  Mode: TCameraLook;
  Detect: Boolean;
  Info: TJSONObject;
begin
  Session := Document(Args);
  Page := IntArg(Args, 'page', 1, 1, Session.Doc.PageCount);
  Level := IntArg(Args, 'level', 0, 0, 100);
  Mode := CameraLook(Args.Get('mode', 'colour'));
  Corners := Default(TCameraQuad);
  Detect := Args.Find('corners') = nil;
  if not Detect then
  begin
    Given := Args.Arrays['corners'];
    if Given.Count <> 8 then raise EPdf.Create('Supply four camera corners as eight numbers');
    for I := Low(Corners) to High(Corners) do
    begin
      Corners[I].X := NumberAt(Given, I * 2);
      Corners[I].Y := NumberAt(Given, I * 2 + 1);
    end;
  end;
  Session.Change('Enhance camera image', EnhanceCameraPage(Session.Doc, Page, Corners, Detect, Mode, Level, FCancelled));
  Info := SessionSummary(Session);
  try
    Used := TJSONArray.Create;
    Info.Add('corners', Used);
    for Point in Corners do
    begin
      Used.Add(Round(Point.X * 100) / 100);
      Used.Add(Round(Point.Y * 100) / 100);
    end;
    Info.Add('detected', Detect);
    Result := Info;
    Info := nil;
  finally
    Info.Free;
  end;
end;

function TPdfCommands.RunInternal(const Tool: string; Args: TJSONObject): TJSONData;
var
  Session: TPdfSession;
  A, SignaturesForRevision: TJSONArray;
  I, J, N: Integer;
  Field, P, Name: string;
  Nested: TJSONObject;
  Info: TJSONObject;
  Metadata: TStringList;
  Allowed: TPdfCapabilities;
  Revisions: TPdfRevisionPoints;
  Signatures: TSignatures;
  Coverage: TIntArray;
  NewBytes: TBytes;
  Candidate: TPdfDocument;
begin
  case Tool of
    'sign_windows_ids': Exit(WindowsSigningIds);
    'tool_search': Exit(ToolList(False, Args.Get('query', '')));
    'tool_call':
      begin
        Name := Args.Strings['name'];
        if Name = 'tool_call' then raise EPdf.Create('tool_call cannot call itself');
        Nested := nil;
        if Args.Find('arguments') <> nil then Nested := Args.Objects['arguments'];
        Exit(Execute(Name, Nested));
      end;
    'doc_open':
      begin
        Session := OpenDocument(Args.Strings['path'], Args.Get('password', ''));
        Info := SessionSummary(Session);
        if Session.OpenPage > 0 then Info.Add('open_page', Session.OpenPage);
        Exit(Info);
      end;
    'doc_create', 'content_list', 'text_edit', 'text_replace', 'page_add_text', 'page_add_image',
    'page_add_link', 'page_crop', 'page_flatten_annotations', 'doc_decorate',
    'doc_reduce', 'doc_export_text', 'doc_export_office':
      Exit(Content(Tool, Args));
    'page_images', 'image_hit', 'image_edit', 'image_save': Exit(Artwork(Tool, Args));
    'fill_sign_add', 'fill_sign_list', 'fill_sign_move', 'fill_sign_flatten', 'fill_sign_date_format',
    'fill_sign_edit', 'fill_sign_delete', 'fill_sign_lock':
      Exit(FillSign(Tool, Args));
    'redact_list', 'redact_mark', 'redact_clear', 'redact_apply': Exit(Redact(Tool, Args));
    'doc_list':
      begin
        A := TJSONArray.Create;
        for I := 0 to FWorkspace.Count - 1 do A.Add(SessionSummary(FWorkspace[I]));
        Exit(A);
      end;
    'doc_close_all':
      begin
        if not Args.Get('discard_changes', False) then
          for I := 0 to FWorkspace.Count - 1 do
            if FWorkspace[I].Dirty then raise EPdf.Create('Save or discard the open document changes first');
        I := FWorkspace.Count;
        while FWorkspace.Count > 0 do FWorkspace.Close(FWorkspace[FWorkspace.Count - 1], True);
        Exit(TJSONObject.Create(['closed', I]));
      end;
    'doc_combine', 'page_rotate', 'page_delete', 'page_reorder', 'page_insert_blank',
    'page_insert_file', 'page_extract', 'doc_split', 'page_move', 'page_reverse',
    'page_duplicate', 'page_replace':
      Exit(Organize(Tool, Args));
    'doc_info', 'page_render', 'text_find', 'text_extract', 'text_word_count', 'page_labels',
    'bookmark_list', 'layer_list', 'attachment_list', 'attachment_save', 'form_fields':
      Exit(View(Tool, Args));
    'comment_list', 'comment_add', 'comment_edit', 'comment_delete', 'comment_set_status', 'comment_mark', 'comment_lock':
      Exit(Review(Tool, Args));
    'ocr_languages', 'ocr_recognize', 'ocr_recognize_files':
      Exit(Ocr(Tool, Args));
    'ocr_words': Exit(OcrWords(Args));
    'ocr_review_apply': Exit(ApplyOcrReview(Args));
    'page_enhance_scan': Exit(EnhanceScan(Args));
    'page_enhance_camera': Exit(EnhanceCamera(Args));
    'doc_print', 'doc_print_preview': Exit(Printing(Tool, Args));
    'bookmark_add', 'bookmark_edit', 'bookmark_delete', 'attachment_add', 'attachment_delete',
    'doc_set_language', 'doc_initial_view', 'doc_sanitize', 'doc_compare', 'accessibility_check',
    'accessibility_fix', 'accessibility_autotag_form_fields', 'accessibility_figures', 'accessibility_set_alt',
    'sign_validate', 'sign_document', 'form_create', 'form_properties', 'form_export_data', 'form_import_data',
    'form_set_props', 'form_delete_field', 'form_tab_order',
    'doc_export_data', 'doc_import_data':
      Exit(Structure(Tool, Args));
  end;
  Session := Document(Args);
  case Tool of
    'doc_save':
      begin
        SaveDocument(Session, Args.Get('path', ''), Args.Get('full', False), Args.Get('flatten_fill_sign', False));
        Info := SessionSummary(Session);
        Info.Add('save_method', Session.SaveMethod);
        if Session.SaveWarning then Info.Add('warning', 'MuPDF reported warnings in the saved PDF');
        Exit(Info);
      end;
    'doc_rename': RenameDocument(Session, Args.Strings['name']);
    'doc_reload': ReloadDocument(Session, Args.Get('discard_changes', False),
      Args.Get('password', Session.SavedPassword));
    'doc_revisions', 'doc_open_revision':
      begin
        Revisions := SavedRevisions(Session.SavedBytes, Session.SavedPassword);
        if Tool = 'doc_open_revision' then
        begin
          if Length(Revisions) = 0 then raise EPdf.Create('The document has no saved revisions');
          I := IntArg(Args, 'revision', 1, 1, Length(Revisions));
          Name := ChangeFileExt(Session.Title, '') + Format(' (revision %d).pdf', [I]);
          Exit(SessionSummary(FWorkspace.Add(Copy(Session.SavedBytes, 0, Revisions[I - 1].EndOffset),
            Session.SavedPassword, '', Name)));
        end;
        Signatures := Session.Doc.Signatures;
        A := TJSONArray.Create;
        try
          for I := 0 to High(Revisions) do
          begin
            SignaturesForRevision := TJSONArray.Create;
            A.Add(TJSONObject.Create(['revision', I + 1, 'end_offset', Revisions[I].EndOffset,
              'size', Revisions[I].EndOffset, 'signatures', SignaturesForRevision]));
            for J := 0 to High(Signatures) do
            begin
              Coverage := Signatures[J].ByteRange;
              N := High(Coverage);
              if (N >= 3) and (Int64(Coverage[N - 1]) + Coverage[N] = Revisions[I].EndOffset) then
                SignaturesForRevision.Add(J + 1);
            end;
          end;
          Exit(A);
        except
          A.Free;
          raise;
        end;
      end;
    'doc_close':
      begin
        FWorkspace.Close(Session, Args.Get('discard_changes', False));
        Exit(TJSONObject.Create(['closed', True]));
      end;
    'doc_undo', 'edit_undo': Session.Undo;
    'doc_redo', 'edit_redo': Session.Redo;
    'doc_unlock': Session.Unlock(Args.Strings['password']);
    'doc_set_metadata':
      begin
        Nested := nil;
        if Args.Find('initial_view') <> nil then
        begin
          Nested := Args.Objects['initial_view'];
          VerifyArgs(FindSpec('doc_initial_view'), Nested);
          if Nested.Find('doc') <> nil then raise EPdf.Create('Initial view settings apply to this document');
        end;
        Metadata := TStringList.Create;
        try
          for Field in InfoKeys do
          begin
            P := LowerCase(Field);
            if Args.Find(P) <> nil then Metadata.Add(Field + '=' + Args.Strings[P]);
          end;
          NewBytes := MetadataPdf(Session.Doc, Metadata);
          if (Nested <> nil) and (Nested.Count > 0) then
          begin
            Candidate := TPdfDocument.Create(NewBytes, Session.Doc.Password);
            try
              NewBytes := UpdateInitialView(Candidate, Nested);
            finally
              Candidate.Free;
            end;
          end;
          Session.Change('Document properties', NewBytes);
        finally
          Metadata.Free;
        end;
      end;
    'doc_protect':
      begin
        Allowed := [];
        if Args.Get('copy', True) then Include(Allowed, pcCopy);
        if Args.Get('assemble', True) then Include(Allowed, pcAssemble);
        if Args.Get('modify', True) then Include(Allowed, pcModify);
        if Args.Get('comments', True) then Include(Allowed, pcComment);
        if Args.Get('forms', True) then Include(Allowed, pcForm);
        if Args.Get('print', True) then Include(Allowed, pcPrint);
        if Args.Get('high_resolution_print', pcPrint in Allowed) then Include(Allowed, pcPrintHigh);
        Session.Change('Password protection', ProtectPdf(Session.Doc, Args.Get('user_password', ''),
          Args.Strings['owner_password'], Allowed), SecretPrep(Args.Strings['owner_password']));
      end;
    'doc_unprotect':
      Session.Change('Remove protection', UnprotectPdf(Session.Doc), '');
    'page_set_label':
      Session.Change('Set page label', SetPageLabelPdf(Session.Doc,
        IntArg(Args, 'page', 1, 1, Session.Doc.PageCount), Args.Strings['label']));
    'page_number':
      Session.Change('Number pages', NumberPagesPdf(Session.Doc,
        IntArg(Args, 'from', 1, 1, Session.Doc.PageCount), IntArg(Args, 'to', 1, 1, Session.Doc.PageCount),
        Args.Get('style', 'decimal'), Args.Get('prefix', ''), Args.Get('start', Int64(1))));
    'layer_set':
      Session.Change('Change layer visibility', SetLayerPdf(Session.Doc,
        IntArg(Args, 'index', 0, 1, 10000), Args.Booleans['visible']));
    'form_fill':
      if Args.Find('values') <> nil then
      begin
        if (Args.Find('field') <> nil) or (Args.Find('value') <> nil) then
          raise EPdf.Create('Provide values or one field and value');
        Session.Change('Fill form fields', SetFormValuesPdf(Session.Doc, Args.Objects['values'], False));
      end
      else
      begin
        if (Args.Get('field', '') = '') or (Args.Find('value') = nil) then
          raise EPdf.Create('Provide values or one field and value');
        Session.Change('Fill form field', SetFormPdf(Session.Doc, Args.Strings['field'], Args.Strings['value'], False));
      end;
    'form_clear':
      Session.Change('Clear form', ResetFormFieldsPdf(Session.Doc, nil));
    'form_reset':
      begin
        A := nil;
        if Args.Find('fields') <> nil then A := Args.Arrays['fields'];
        Session.Change('Clear form', ResetFormFieldsPdf(Session.Doc, A));
      end;
    else raise EPdf.Create('Unknown tool ' + Tool);
  end;
  Result := SessionSummary(Session);
end;

function TPdfCommands.Execute(const Tool: string; Args: TJSONObject): TJSONData;
var
  Temporary: TJSONObject;
  Spec: TToolSpec;
begin
  Spec := FindSpec(Tool);
  Temporary := nil;
  if Args = nil then
  begin
    Temporary := TJSONObject.Create;
    Args := Temporary;
  end;
  try
    VerifyArgs(Spec, Args);
    Result := RunInternal(Tool, Args);
  finally
    Temporary.Free;
  end;
end;

end.
