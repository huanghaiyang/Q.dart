import 'package:Q/src/Application.dart';
import 'package:Q/src/ApplicationStage.dart';
import 'package:Q/src/aware/CloseableAware.dart';
import 'package:Q/src/delegate/AbstractDelegate.dart';
import 'package:Q/src/delegate/ApplicationHttpServerDelegate.dart';
import 'package:Q/src/delegate/ApplicationLifecycleDelegate.dart';
import 'package:Q/src/listener/ApplicationListenerType.dart';

abstract class ApplicationClosableDelegate extends CloseableAware with AbstractDelegate {
  factory ApplicationClosableDelegate(Application application) => _ApplicationClosableDelegate(application);

  factory ApplicationClosableDelegate.from(Application application) {
    return application.getDelegate(ApplicationClosableDelegate);
  }

  @override
  Future<dynamic> close({Duration drainTimeout});
}

class _ApplicationClosableDelegate implements ApplicationClosableDelegate {
  final Application application;

  _ApplicationClosableDelegate(this.application);

  @override
  Future<dynamic> close({Duration drainTimeout = const Duration(seconds: 5)}) async {
    this.application.applicationContext.currentStage = ApplicationStage.STOPPING;
    dynamic prevCloseableResult =
        await ApplicationHttpServerDelegate.from(application).close(drainTimeout: drainTimeout);
    // 触发应用关闭事件
    this.application.trigger(ApplicationListenerType.CLOSE, [prevCloseableResult]);
    ApplicationLifecycleDelegate applicationLifecycleDelegate = ApplicationLifecycleDelegate.from(this.application);
    await applicationLifecycleDelegate.onClose(prevCloseableResult);
    this.application.applicationContext.currentStage = ApplicationStage.STOPPED;
    return prevCloseableResult;
  }
}
