#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CommonCrypto/CommonDigest.h>
#import <cups/cups.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static NSString *hash(NSData *d) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString string]; for (int i = 0; i < 6; i++) [s appendFormat:@"%02x", h[i]]; return s;
}
static BOOL selectPaper(NSPrintInfo *info, NSString *wanted) {
    PMPrinter pr = NULL; CFArrayRef list = NULL;
    PMSessionGetCurrentPrinter((PMPrintSession)info.PMPrintSession, &pr);
    PMPrinterGetPaperList(pr, &list);
    for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
        PMPaper p = (PMPaper)CFArrayGetValueAtIndex(list, i); CFStringRef n = NULL; PMPaperGetPPDPaperName(p, &n);
        if (![(__bridge NSString *)n isEqual:wanted]) continue;
        PMPageFormat f = NULL; PMCreatePageFormatWithPMPaper(&f, p);
        PMCopyPageFormat(f, (PMPageFormat)info.PMPageFormat); [info updateFromPMPageFormat]; return YES;
    }
    return NO;
}
@interface V : NSView @end
@implementation V - (void)drawRect:(NSRect)r { [NSColor.redColor set]; NSRectFill(NSInsetRect(self.bounds, 40, 40)); } @end

int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    NSString *which = @(argv[1]);
    printf("[%s] sandbox=%d ", argv[1], getenv("APP_SANDBOX_CONTAINER_ID") != NULL);
    // A JPEG as the app would make it.
    CGColorSpaceRef sp = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, 1248, 1872, 8, 0, sp, kCGImageAlphaNoneSkipLast);
    for (int i = 0; i < 400; i++) { CGContextSetRGBFillColor(c, (i*37%256)/255.0, (i*91%256)/255.0, (i*53%256)/255.0, 1); CGContextFillRect(c, CGRectMake(i*31%1200, i*57%1800, 90, 70)); }
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"probe.jpg"]];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.jpeg"), 1, NULL);
    CGImageDestinationAddImage(d, CGBitmapContextCreateImage(c), (__bridge CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @1.0});
    CGImageDestinationFinalize(d);
    NSData *data = [NSData dataWithContentsOfURL:url];
    printf("jpeg %lu %s\n", data.length, hash(data).UTF8String);
    const unsigned char *b = data.bytes;
    for (NSUInteger i = 2; i + 9 < data.length && b[i] == 0xFF;) { int m = b[i+1], l = b[i+2]*256+b[i+3];
        printf(" %02x:%d", m, l); if (m == 0xC0 || m == 0xC2) printf("(sampling %02x %02x %02x)", b[i+11], b[i+14], b[i+17]); if (m == 0xDA) break; i += 2 + l; }
    printf("\n");

    NSString *name = nil; for (NSString *n in NSPrinter.printerNames) if ([n.lowercaseString containsString:@"selphy"]) name = n;
    if (!name) { printf("no printer\n"); return 1; }
    NSPrintInfo *info = [NSPrintInfo.sharedPrintInfo copy];
    info.printer = [NSPrinter printerWithName:name];
    printf("select %d paper %s\n", selectPaper(info, @"Postcard.Fullbleed"), info.paperName.UTF8String);
    PMPrintSettings st = (PMPrintSettings)info.PMPrintSettings;
    PMPrinter pr = NULL; PMSessionGetCurrentPrinter((PMPrintSession)info.PMPrintSession, &pr);

    if ([which hasPrefix:@"pm"]) {
        CFArrayRef types = NULL; OSStatus s = PMPrinterGetMimeTypes(pr, st, &types);
        printf("mime %d %s\n", (int)s, [[(__bridge NSArray *)types componentsJoinedByString:@","] UTF8String]);
        if (![which isEqual:@"pm-plain"]) printf("set %d\n", (int)PMPrintSettingsSetValue(st, CFSTR("print-scaling"), CFSTR("fill"), false));
        if ([which isEqual:@"pm-copies"]) PMSetCopies(st, 2, false);
        PMPrintSettingsSetJobName(st, (__bridge CFStringRef)[@"probe " stringByAppendingString:which]);
        CFStringRef opts = NULL; PMPrintSettingsToOptions(st, &opts); printf("options %s\n", ((__bridge NSString *)opts).UTF8String);
        s = PMPrinterPrintWithFile(pr, st, (PMPageFormat)info.PMPageFormat, CFSTR("image/jpeg"), (__bridge CFURLRef)url);
        printf("PMPrinterPrintWithFile %d\n", (int)s);
    } else if ([which hasPrefix:@"cups"]) {
        cups_dest_t *dests = NULL; int n = cupsGetDests2(CUPS_HTTP_DEFAULT, &dests); cups_dest_t *dest = NULL;
        for (int i = 0; i < n; i++) if (strcasestr(dests[i].name, "selphy")) dest = &dests[i];
        cups_option_t *o = NULL; int k = 0;
        k = cupsAddOption("PageSize", "Postcard.Fullbleed", k, &o);
        k = cupsAddOption("print-scaling", "fill", k, &o);
        k = cupsAddOption("document-format", "image/jpeg", k, &o);
        if ([which isEqual:@"cups-copies"]) k = cupsAddOption("copies", "2", k, &o);
        int job = cupsPrintFile2(CUPS_HTTP_DEFAULT, dest->name, url.path.fileSystemRepresentation, [@"probe " stringByAppendingString:which].UTF8String, k, o);
        printf("cupsPrintFile2 job %d %s\n", job, cupsLastErrorString());
    } else {
        info.topMargin = info.bottomMargin = info.leftMargin = info.rightMargin = 0;
        NSPrintOperation *op = [NSPrintOperation printOperationWithView:[[V alloc] initWithFrame:NSMakeRect(0,0,info.paperSize.width,info.paperSize.height)] printInfo:info];
        op.showsPrintPanel = NO; op.showsProgressPanel = NO; op.jobTitle = @"probe normal";
        printf("operation %d\n", [op runOperation]);
    }
    return 0;
} }
