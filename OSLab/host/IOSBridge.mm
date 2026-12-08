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
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(foregrounded:) name:UIApplicationDidBecomeActiveNotification object:nil];
 UISegmentedControl *selector=[[UISegmentedControl alloc] initWithItems:@[@"Spyder OS",@"Root"]];
 selector.selectedSegmentIndex=0;selector.accessibilityLabel=@"Рабочая среда / Workspace";
 [selector setTitleTextAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]} forState:UIControlStateNormal];
 [selector addTarget:self action:@selector(workspaceChanged:) forControlEvents:UIControlEventValueChanged];
 UIView *bar=[UIView new];bar.backgroundColor=UIColor.systemBackgroundColor;
 _container=[UIView new];_container.clipsToBounds=YES;
 for(UIView *v in @[bar,selector,_container])v.translatesAutoresizingMaskIntoConstraints=NO;
 [self.view addSubview:bar];[bar addSubview:selector];[self.view addSubview:_container];
 UILayoutGuide *safe=self.view.safeAreaLayoutGuide;
 [NSLayoutConstraint activateConstraints:@[[bar.topAnchor constraintEqualToAnchor:safe.topAnchor],[bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[bar.heightAnchor constraintEqualToConstant:34],[selector.centerXAnchor constraintEqualToAnchor:bar.centerXAnchor],[selector.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],[selector.widthAnchor constraintEqualToConstant:148],[selector.heightAnchor constraintEqualToConstant:28],[_container.topAnchor constraintEqualToAnchor:bar.bottomAnchor],[_container.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[_container.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],[_container.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]]];
}
-(void)viewDidAppear:(BOOL)animated {
 [super viewDidAppear:animated];[self startRuntime];
}
-(void)startRuntime {
 if(_runtime||_failure)return;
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
 _failure.text=[NSString stringWithFormat:@"Spyder OS Lab could not start.\n\n%@\n\nSwitch to Root and reopen Spyder OS after updating the build.",details?:@"Unknown startup error."];
 _failure.frame=_container.bounds;_failure.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[_container addSubview:_failure];
}
-(void)tearDownRuntime {
 if(_runtime){_runtime->identity.lock();if(_runtime->window)_runtime->window->hide();}
 [_qtView removeFromSuperview];_qtView=nil;_runtime.reset();
}
-(void)backgrounded:(NSNotification *)notification {
 self.view.hidden=YES;[self tearDownRuntime];
}
-(void)foregrounded:(NSNotification *)notification {
 if(!self.presentingViewController || self.isBeingDismissed)return;
 self.view.hidden=NO;[self startRuntime];
}
-(void)workspaceChanged:(UISegmentedControl *)sender { if(sender.selectedSegmentIndex==1)[self exitLab]; }
-(void)exitLab { [self tearDownRuntime];[self dismissViewControllerAnimated:YES completion:nil]; }
-(void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated];if(self.isBeingDismissed||self.presentingViewController==nil){[self tearDownRuntime];} }
-(void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self];[self tearDownRuntime]; }
@end
static void presentLab(void *parent, BOOL animated) {
 UIViewController *vc=(__bridge UIViewController*)parent;if(!vc||vc.presentedViewController)return;
 SpyderLabController *lab=[SpyderLabController new];lab.modalPresentationStyle=UIModalPresentationFullScreen;[vc presentViewController:lab animated:animated completion:nil];
}
extern "C" __attribute__((visibility("default"))) void SpyderLabPresent(void *parent) { presentLab(parent, YES); }
extern "C" __attribute__((visibility("default"))) void SpyderLabPresentWithoutAnimation(void *parent) { presentLab(parent, NO); }
