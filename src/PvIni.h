// PvIni — tiny ordered INI reader (sections preserve file order, which the
// filter contract depends on: the FIRST matching filter wins).
#pragma once
#import <Foundation/Foundation.h>

@interface PvIniSection : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *values;
- (NSString *)stringFor:(NSString *)key fallback:(NSString *)fb;   // key case-insensitive
- (int)intFor:(NSString *)key fallback:(int)fb;
- (BOOL)boolFor:(NSString *)key fallback:(BOOL)fb;
@end

@interface PvIni : NSObject
@property (nonatomic, strong) NSMutableArray<PvIniSection *> *sections;
+ (instancetype)load:(NSString *)path;               // empty object when missing
- (PvIniSection *)section:(NSString *)name;          // case-insensitive, or nil
@end
