// PvFilter — the Filters.ini contract (same as the Windows plugin):
// each section is a filter; a leading '-' in the name disables it; a filter
// matches on Extension= (comma list) OR Language= (highlighter name); the
// FIRST match wins. Command= runs with %1 = input file and %2 = output file;
// no %1 → the document is piped to stdin; no %2 → stdout is the result.
// Empty stdout → stderr wrapped in <pre style="color: darkred">.
#pragma once
#import <Foundation/Foundation.h>
#import "PvIni.h"

@interface PvFilterMatch : NSObject
@property (nonatomic, copy) NSString *name;       // section name
@property (nonatomic, copy) NSString *command;    // raw Command= value
@end

// First enabled filter whose Extension list contains `ext` (case-insensitive,
// with dot) or whose Language equals `langName`. nil when none.
PvFilterMatch *PvFindFilter(PvIni *filters, NSString *ext, NSString *langName);

// Run `match` over the document. docPath may be empty (untitled). When the
// buffer is modified or untitled, a temp copy with the document's extension
// is used for %1. Completion fires on the main queue with the HTML to show.
void PvRunFilter(PvFilterMatch *match, NSString *docPath, BOOL modified,
                 NSData *docBytes, void (^completion)(NSString *html));
