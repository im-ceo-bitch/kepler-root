#if !__has_feature(objc_arc)
#error Spyder Lab Objective-C++ bridge requires ARC.
#endif
#import <UIKit/UIKit.h>
#include <QGuiApplication>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QCoreApplication>
#include <QByteArray>
#include <memory>
#include "Runtime.h"
// Experimental UIKit/Qt bridge. No RootStore or production credentials.
static QGuiApplication *qtApp=nullptr;
static int qtArgc=2;
static char qtName[]="SpyderOSLab";
static char qtEffects[]="--spyder-gpu-effects";
static char *qtArgv[]={qtName,qtEffects,nullptr};
@interface SpyderLabController : UIViewController
@end
@implementation SpyderLabController {
 std::unique_ptr<Runtime> _runtime;
 UIView *_qtView;
 UIView *_container;
 UITextView *_failure;
}
-(void)viewDidLoad {
 [super viewDidLoad];self.view.backgroundColor=UIColor.blackColor;
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backgrounded:) name:UIApplicationDidEnterBackgroundNotification object:nil];
 UIButton *exit=[UIButton buttonWithType:UIButtonTypeSystem];[exit setTitle:@"‹  Exit OS Lab" forState:UIControlStateNormal];[exit addTarget:self action:@selector(exitLab) forControlEvents:UIControlEventTouchUpInside];
 UILabel *label=[UILabel new];label.text=@"DEVNET LAB";label.textColor=UIColor.secondaryLabelColor;label.font=[UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
 UIView *bar=[UIView new];bar.backgroundColor=UIColor.systemBackgroundColor;
 _container=[UIView new];_container.clipsToBounds=YES;
 for(UIView *v in @[bar,exit,label,_container])v.translatesAutoresizingMaskIntoConstraints=NO;
 [self.view addSubview:bar];[bar addSubview:exit];[bar addSubview:label];[self.view addSubview:_container];
 UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
 [NSLayoutConstraint activateConstraints:@[[bar.topAnchor constraintEqualToAnchor:safe.topAnchor],[bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[bar.heightAnchor constraintEqualToConstant:44],[exit.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:16],[exit.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],[label.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-16],[label.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],[_container.topAnchor constraintEqualToAnchor:bar.bottomAnchor],[_container.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[_container.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[_container.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]]];
}
-(void)viewDidAppear:(BOOL)animated {
 [super viewDidAppear:animated];if(_runtime||_failure)return;
 if(!QCoreApplication::instance()){qtApp=new QGuiApplication(qtArgc,qtArgv);qtApp->setQuitOnLastWindowClosed(false);QQuickStyle::setStyle("Basic");}
 if(!qobject_cast<QGuiApplication*>(QCoreApplication::instance())){[self failWithDetails:@"LAB-01: QGuiApplication is unavailable."];return;}
 _runtime=std::make_unique<Runtime>();
 if(!_runtime->load(true)){
  const QByteArray utf8=_runtime->startupError.toUtf8();
  NSString *details=[NSString stringWithUTF8String:utf8.constData()];
  _runtime.reset();[self failWithDetails:details];return;
 }
 QQuickWindow *w=_runtime->window;w->setFlags(Qt::SubWindow);w->setGeometry(0,0,int(_container.bounds.size.width),int(_container.bounds.size.height));w->show();
 _qtView=(__bridge UIView*)reinterpret_cast<void*>(w->winId());if(!_qtView){_runtime.reset();[self failWithDetails:@"LAB-05: Qt did not provide a native UIView."];return;}
 [_container addSubview:_qtView];_qtView.frame=_container.bounds;_qtView.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
}
-(void)viewDidLayoutSubviews { [super viewDidLayoutSubviews];if(_runtime&&_qtView){_qtView.frame=_container.bounds;_runtime->window->resize(int(_container.bounds.size.width),int(_container.bounds.size.height));} }
-(void)failWithDetails:(NSString *)details {
 _failure=[UITextView new];_failure.backgroundColor=UIColor.blackColor;
 _failure.textColor=UIColor.whiteColor;_failure.font=[UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
 _failure.editable=NO;_failure.selectable=YES;_failure.textContainerInset=UIEdgeInsetsMake(24,16,24,16);
 _failure.text=[NSString stringWithFormat:@"Spyder OS Lab could not start.\n\n%@\n\nExit OS Lab and reopen after updating the build.",details?:@"Unknown startup error."];
 _failure.frame=_container.bounds;_failure.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[_container addSubview:_failure];
}
-(void)tearDownRuntime {
 if(_runtime){_runtime->identity.lock();if(_runtime->window)_runtime->window->hide();}
 [_qtView removeFromSuperview];_qtView=nil;_runtime.reset();
}
-(void)backgrounded:(NSNotification *)notification {
 self.view.hidden=YES;[self tearDownRuntime];[self dismissViewControllerAnimated:NO completion:nil];
}
-(void)exitLab { [self tearDownRuntime];[self dismissViewControllerAnimated:YES completion:nil]; }
-(void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated];if(self.isBeingDismissed||self.presentingViewController==nil){[self tearDownRuntime];} }
-(void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self];[self tearDownRuntime]; }
@end
extern "C" __attribute__((visibility("default"))) void SpyderLabPresent(void *parent) {
 UIViewController *vc=(__bridge UIViewController*)parent;if(!vc||vc.presentedViewController)return;
 SpyderLabController *lab=[SpyderLabController new];lab.modalPresentationStyle=UIModalPresentationFullScreen;[vc presentViewController:lab animated:YES completion:nil];
}
