#import <Cocoa/Cocoa.h>


@protocol PIPViewControllerDelegate;

@interface PIPViewController : NSViewController

@property(nonatomic, copy, nullable) NSString* name;
@property(nonatomic, weak, nullable) id<PIPViewControllerDelegate> delegate;
@property(nonatomic, weak, nullable) NSWindow* replacementWindow;
@property(nonatomic) NSRect replacementRect;
@property(nonatomic) bool playing;
@property(nonatomic) NSSize aspectRatio;

- (void)presentViewControllerAsPictureInPicture:(NSViewController*)viewController;

@end

@protocol PIPViewControllerDelegate <NSObject>

@optional
- (BOOL)pipShouldClose:(PIPViewController*)pip;
- (void)pipWillClose:(PIPViewController*)pip;
- (void)pipDidClose:(PIPViewController*)pip;
- (void)pipActionPlay:(PIPViewController*)pip;
- (void)pipActionPause:(PIPViewController*)pip;
- (void)pipActionStop:(PIPViewController*)pip;

@end
