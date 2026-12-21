import 'package:flutter_test/flutter_test.dart';
import 'package:shift_study/platform/app_version_bridge.dart';

void main() {
  test('release channel reflects the installed package and build type', () {
    expect(
      _version(
        packageName: 'app.shiftstudy.mobile',
        buildType: 'release',
      ).releaseChannel,
      'Stable',
    );
    expect(
      _version(
        packageName: 'app.shiftstudy.mobile',
        buildType: 'debug',
      ).releaseChannel,
      'Development',
    );
    expect(
      _version(
        packageName: 'app.shiftstudy.mobile.review',
        buildType: 'debug',
      ).releaseChannel,
      'Review',
    );
    expect(
      _version(
        packageName: 'app.shiftstudy.mobile.visualreview',
        buildType: 'debug',
      ).releaseChannel,
      'Visual review',
    );
    expect(
      _version(
        packageName: 'unrecognized.package',
        buildType: 'release',
      ).releaseChannel,
      isNull,
    );
    expect(
      _version(packageName: 'app.shiftstudy.mobile').releaseChannel,
      isNull,
    );
  });

  test('platform version parser rejects unknown build types', () {
    expect(
      () => InstalledAppVersion.fromPlatformValue({
        'name': '0.4.1',
        'code': 62061,
        'packageName': 'app.shiftstudy.mobile',
        'buildType': 'unknown',
      }),
      throwsFormatException,
    );
  });
}

InstalledAppVersion _version({String? packageName, String? buildType}) =>
    InstalledAppVersion(
      name: '0.4.1',
      code: 62061,
      packageName: packageName,
      buildType: buildType,
    );
