import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Simplified Chinese localization for all `prism_ui` built-in labels.
class DriftlessUiLocalizations extends UiLocalizations {
  DriftlessUiLocalizations();

  static final _instance = DriftlessUiLocalizations();

  static const LocalizationsDelegate<UiLocalizations> delegate =
      _DriftlessUiLocalizationsDelegate();

  @override
  String get back => '返回';

  @override
  String get cancel => '取消';

  @override
  String get clearSearch => '清除搜索';

  @override
  String get close => '关闭';

  @override
  String get copy => '复制';

  @override
  String get cut => '剪切';

  @override
  String get dialog => '对话框';

  @override
  String get hidePassword => '隐藏密码';

  @override
  String get more => '更多';

  @override
  String get noSearchResults => '无搜索结果';

  @override
  String get paste => '粘贴';

  @override
  String get reset => '重置';

  @override
  String get select => '选择';

  @override
  String get search => '搜索';

  @override
  String get selectAll => '全选';

  @override
  String get showLess => '收起';

  @override
  String get showMore => '展开';

  @override
  String get showPassword => '显示密码';

  @override
  String get sort => '排序';

  @override
  String get submit => '确定';
}

class _DriftlessUiLocalizationsDelegate
    extends LocalizationsDelegate<UiLocalizations> {
  const _DriftlessUiLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<UiLocalizations> load(Locale locale) =>
      SynchronousFuture<UiLocalizations>(DriftlessUiLocalizations._instance);

  @override
  bool shouldReload(_DriftlessUiLocalizationsDelegate old) => false;
}
