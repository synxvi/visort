// 配置模型单元测试 —— 验证 W1 核心数据结构
// 验证：默认值、JSON 往返、normalize 校验规则、profile 增删

import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:visort_flutter/core/config/models.dart';
import 'package:visort_flutter/core/config/profiles_service.dart';
import 'package:visort_flutter/core/i18n/i18n.dart' show resolveLanguage;

void main() {
  group('AppConfig 默认值', () {
    test('默认配置正确', () {
      final c = AppConfig.defaults();
      expect(c.activeProfile, 'Default');
      expect(c.profiles, contains('Default'));
      expect(c.language, 'system'); // 默认跟随系统语言（曾为 'en'，i18n 改造后更新）
      expect(c.lastSourceDir, '');
      expect(c.lastDestParent, '');
      final p = c.activeProfileData;
      // defaults 单 Profile 空 folders（首启动用户自建；曾含单个
      // key='A'/label='General' 模板，语义演变后测试同步更新）。
      expect(p.folders, isEmpty);
      expect(p.actionKeys.undo, 'Z');
      expect(p.actionKeys.delete, 'X');
      expect(p.actionKeys.skip, 'C');
    });

    // 出厂默认值清单（2026-12-07 用户核对定稿）。改默认值必须同步改这里——
    // 默认值散在构造参数与 fromJson 兜底两处，没有集中对照时漂了没人知道
    // （抽屉动画「清单写快速、代码是舒适」即此）。
    test('出厂默认值清单：defaults 与缺键旧 JSON 的兜底一致', () {
      // 相册页 / Sort 页：网格、3 列、名称升序。图片浏览器：网格、4 列、
      // 创建日期降序。回收站按删除日期降序、收藏按收藏日期降序，都是 4 列。
      // 设置：默认首页相册页、抽屉动画快速、删除提醒/图片信息索引/空闲
      // 预缓存打开、缓存配额 512MB。
      void expectDefaults(AppConfig c) {
        expect(c.language, 'system');
        expect(c.galleryLayout, HomeLayout.grid);
        expect(c.galleryGridColumns, 3);
        expect(c.homeLayout, HomeLayout.grid);
        expect(c.homeGridColumns, 3);
        expect(c.albumSortBy, SortBy.name);
        expect(c.albumSortAsc, isTrue);
        expect(c.photoTimelineView, isFalse); // false = 沉浸网格
        expect(c.photoGridColumns, 4);
        expect(c.photoSortBy, SortBy.dateCreated);
        expect(c.photoSortAsc, isFalse);
        expect(c.trashSortBy, SortBy.dateTrashed);
        expect(c.trashSortAsc, isFalse);
        expect(c.trashGridColumns, 4);
        expect(c.favSortBy, SortBy.dateFavorited);
        expect(c.favSortAsc, isFalse);
        expect(c.favoritesGridColumns, 4);
        expect(c.defaultHomePage, DefaultHomePage.gallery);
        expect(c.drawerAnimSpeed, DrawerAnimSpeed.fast);
        expect(c.deleteConfirmEnabled, isTrue);
        expect(c.mlIndexEnabled, isTrue);
        expect(c.precacheEnabled, isTrue);
        expect(c.precacheQuotaMb, 512);
      }

      expectDefaults(AppConfig.defaults());
      // 升级用户的旧 JSON 不含后加的键 → 逐键回退，须与出厂默认一致。
      expectDefaults(AppConfig.fromJson({
        'active_profile': 'Default',
        'profiles': {'Default': <String, dynamic>{}},
      }));
    });

    test('语言首启决断：中文系统→中文，其余→英文兜底；落定后不再跟随', () {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      final dispatcher = binding.platformDispatcher;
      // 测试环境系统语言默认 en_US。
      expect(resolveLanguage('system'), 'en');
      dispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(dispatcher.clearLocaleTestValue);
      expect(resolveLanguage('system'), 'zh');
      // 已落定（zh/en）的原样返回，不看系统语言。
      expect(resolveLanguage('en'), 'en');
      expect(resolveLanguage('zh'), 'zh');
    });
  });

  group('JSON 往返', () {
    test('toJson / fromJson 可逆', () {
      final original = AppConfig(
        activeProfile: 'Work',
        profiles: {
          'Work': Profile(
            folders: [
              FolderTemplate(key: 'A', label: 'Photos'),
              FolderTemplate(key: 'S', label: 'Screens'),
            ],
            actionKeys: ActionKeys(undo: 'Z', delete: 'X', skip: 'C'),
          ),
        },
        language: 'zh',
        lastSourceDir: 'D:/src',
        lastDestParent: 'D:/dest',
      );
      final json = original.toJson();
      final restored = AppConfig.fromJson(json);
      expect(restored.activeProfile, 'Work');
      expect(restored.language, 'zh');
      expect(restored.lastSourceDir, 'D:/src');
      expect(restored.profiles['Work']!.folders.length, 2);
      expect(restored.profiles['Work']!.folders[0].label, 'Photos');
    });

    test('裸列表（旧格式）兼容为 Default profile', () {
      final restored = AppConfig.fromJson({
        'active_profile': 'Default',
        'profiles': [
          {'key': 'a', 'label': 'x'}
        ],
      });
      // key 统一大写
      expect(restored.profiles['Default']!.folders.single.key, 'A');
      expect(restored.profiles['Default']!.folders.single.label, 'x');
    });
  });

  group('normalizeFolderTemplates 校验', () {
    final service = ProfilesService();

    test('空列表 → need_folder', () {
      try {
        service.normalizeFolderTemplates([]);
        fail('应抛异常');
      } on TemplateValidationException catch (e) {
        expect(e.i18nKey, 'need_folder');
      }
    });

    test('key 非 1 字符 → row_key_len', () {
      try {
        service.normalizeFolderTemplates([
          {'key': 'AB', 'label': 'x'}
        ]);
        fail('应抛异常');
      } on TemplateValidationException catch (e) {
        expect(e.i18nKey, 'row_key_len');
        expect(e.args.first, 1);
      }
    });

    test('key 重复 → row_dup', () {
      try {
        service.normalizeFolderTemplates([
          {'key': 'a', 'label': 'x'},
          {'key': 'A', 'label': 'y'},
        ]);
        fail('应抛异常');
      } on TemplateValidationException catch (e) {
        expect(e.i18nKey, 'row_dup');
        expect(e.args[0], 2);
      }
    });

    test('label 空 → row_empty', () {
      try {
        service.normalizeFolderTemplates([
          {'key': 'a', 'label': '   '}
        ]);
        fail('应抛异常');
      } on TemplateValidationException catch (e) {
        expect(e.i18nKey, 'row_empty');
      }
    });

    test('合法输入 → key 大写化、label trim', () {
      final result = service.normalizeFolderTemplates([
        {'key': 'a', 'label': '  Photos  '},
        {'key': 's', 'label': 'Screens'},
      ]);
      expect(result[0].key, 'A');
      expect(result[0].label, 'Photos');
      expect(result[1].key, 'S');
    });
  });

  group('computeDestinationFolders', () {
    final service = ProfilesService();

    test('Windows 反斜杠分隔', () {
      final dirs = service.computeDestinationFolders(
        r'D:\Photos',
        [FolderTemplate(key: 'A', label: 'General')],
      );
      expect(dirs.single.path, r'D:\Photos\General');
    });

    test('正斜杠分隔', () {
      final dirs = service.computeDestinationFolders(
        'D:/Photos/',
        [FolderTemplate(key: 'A', label: 'General')],
      );
      expect(dirs.single.path, 'D:/Photos/General');
    });
  });

  group('Profile 增删', () {
    final service = ProfilesService();

    test('新建 profile', () {
      var config = AppConfig.defaults();
      final r = service.createProfile(config, 'Work');
      config = r.config;
      expect(r.error, isNull);
      expect(config.profiles, contains('Work'));
      expect(config.activeProfile, 'Work');
      // 新建用默认 action_keys（Z/X/C）
      expect(config.profiles['Work']!.actionKeys.delete, 'X');
      // 全新初始状态：不复制当前 profile——目标子目录仅一条默认模板
      final folders = config.profiles['Work']!.folders;
      expect(folders.length, 1);
      expect(folders.single.key, 'A');
      expect(folders.single.label, 'General');
    });

    test('禁止删除最后一个 profile', () {
      var config = AppConfig.defaults();
      final r = service.deleteProfile(config, 'Default');
      expect(r.error, 'keep_one_profile');
      expect(config.profiles.length, 1);
    });

    test('删除 active 后自动切换', () {
      var config = AppConfig.defaults();
      config = service.createProfile(config, 'Work').config;
      final r = service.deleteProfile(config, 'Work');
      config = r.config;
      expect(config.activeProfile, 'Default');
    });
  });
}
