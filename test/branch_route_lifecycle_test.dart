import 'package:cnattendance/features/daily_records/active_mission_floating_button.dart';
import 'package:cnattendance/features/daily_records/branch_mission_editor.dart';
import 'package:cnattendance/features/daily_records/branch_route_model.dart';
import 'package:cnattendance/features/daily_records/branch_route_storage.dart';
import 'package:cnattendance/features/daily_records/branch_route_tracker_service.dart';
import 'package:cnattendance/features/daily_records/daily_records_api.dart';
import 'package:cnattendance/features/daily_records/quick_create.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Branch Route Lifecycle & Offline Storage', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      BranchRouteStorage.activeRouteNotifier.value = null;
      await BranchRouteTrackerService.instance.stop();
      BranchRouteTrackerService.instance.permissionOverrideForTesting = true;
      BranchRouteTrackerService.instance.skipNativeTrackingForTesting = true;
    });

    tearDown(() {
      BranchRouteTrackerService.instance.permissionOverrideForTesting = null;
      BranchRouteTrackerService.instance.skipNativeTrackingForTesting = false;
    });

    test('Branch Route tracking requires GPS and background location access',
        () async {
      final tracker = BranchRouteTrackerService.instance;
      tracker.permissionOverrideForTesting = false;

      expect(await tracker.requestRequiredPermissions(), isFalse);
      expect(
        await tracker.start('route_without_permission',
            requestPermissions: false),
        isFalse,
      );
      expect(tracker.isTracking.value, isFalse);
    });

    test('RouteCheckpoint serializes and deserializes correctly', () {
      final now = DateTime.now();
      final cp = RouteCheckpoint(
        id: 'cp_1',
        branchName: 'សាខាទី២ - សែនសុខ (Sen Sok)',
        arrivedAt: now,
        latitude: 11.5832,
        longitude: 104.8912,
        notes: 'ថតរូបម៉ូដសម្លៀកបំពាក់ថ្មីបាន ១៥ ម៉ូដ',
        photoPaths: ['/tmp/photo1.jpg', '/tmp/photo2.jpg'],
      );

      final map = cp.toMap();
      expect(map['id'], equals('cp_1'));
      expect(map['branch_name'], contains('សែនសុខ'));
      expect(map['latitude'], equals(11.5832));
      expect(map['notes'], contains('១៥ ម៉ូដ'));
      expect(map['photo_paths'].length, equals(2));

      final restored = RouteCheckpoint.fromMap(map);
      expect(restored.id, equals('cp_1'));
      expect(restored.branchName, equals(cp.branchName));
      expect(restored.latitude, equals(11.5832));
      expect(restored.photoPaths.length, equals(2));
    });

    test('BranchRoute calculates duration and formatted timer strings', () {
      final startTime = DateTime.now()
          .subtract(const Duration(hours: 2, minutes: 35, seconds: 10));
      final route = BranchRoute(
        id: 'route_101',
        purpose: 'ចុះថតរូប និងវីដេអូប្រចាំសប្តាហ៍',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: [
          'សាខាទី២ - សែនសុខ (Sen Sok)',
          'សាខាទី៣ - ច្បារអំពៅ (Chbar Ampov)'
        ],
        status: 'processing',
        startTime: startTime,
        startLatitude: 11.5682,
        startLongitude: 104.8921,
        startSelfiePath: '/tmp/start_selfie.jpg',
      );

      expect(route.isProcessing, isTrue);
      expect(route.isCompleted, isFalse);
      expect(route.currentDuration.inMinutes, greaterThanOrEqualTo(155));
      expect(route.formattedDuration, contains('2 ម៉ោង'));
      expect(route.liveTimerString, contains('02:35'));
    });

    test(
        'BranchRoute serializes and deserializes supporting photos, files, and links',
        () {
      final route = BranchRoute(
        id: 'route_support_1',
        purpose: 'ចុះថតរូបផលិតផល 📸 ហាងទួលគោក',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: [],
        status: 'processing',
        startTime: DateTime.now(),
        supportingPhotos: ['/tmp/compressed_1.jpg', '/tmp/compressed_2.jpg'],
        supportingFiles: ['/tmp/catalog.pdf', '/tmp/price.xlsx'],
        supportingLinks: [
          'https://drive.google.com/test',
          'https://t.me/channel'
        ],
      );

      final map = route.toMap();
      expect(map['supporting_photos'].length, equals(2));
      expect(map['supporting_files'].length, equals(2));
      expect(map['supporting_links'].length, equals(2));

      final restored = BranchRoute.fromMap(map);
      expect(restored.supportingPhotos.first, equals('/tmp/compressed_1.jpg'));
      expect(restored.supportingFiles.last, equals('/tmp/price.xlsx'));
      expect(restored.supportingLinks.first, contains('drive.google.com'));
    });

    test('BranchRoute persists GPS breadcrumbs and server record identity', () {
      final point = RouteTrackPoint(
        recordedAt: DateTime.utc(2026, 12, 4, 7),
        latitude: 11.5564,
        longitude: 104.9282,
        accuracyMeters: 18,
      );
      final route = BranchRoute(
        id: 'route_track_1',
        purpose: 'Visit branch',
        originBranch: 'Main branch',
        targetBranches: const ['North branch'],
        status: 'processing',
        startTime: DateTime.utc(2026, 12, 4, 7),
        trackPoints: [point],
        serverEntryId: 42,
      );

      final restored = BranchRoute.fromJson(route.toJson());
      expect(restored.trackPoints, hasLength(1));
      expect(restored.trackPoints.single.latitude, point.latitude);
      expect(restored.trackPoints.single.accuracyMeters, 18);
      expect(restored.serverEntryId, 42);
    });

    test(
        'BranchRouteStorage handles active route lifecycle and history archiving',
        () async {
      // 1. Initially no active route
      expect(await BranchRouteStorage.getActiveRoute(), isNull);

      // 2. Start mission: save active route with status 'processing'
      final route = BranchRoute(
        id: 'route_202',
        purpose: 'ត្រួតពិនិត្យស្តុក និងថតទិដ្ឋភាពហាង',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: ['សាខាទី២ - សែនសុខ (Sen Sok)'],
        status: 'processing',
        startTime: DateTime.now(),
        startLatitude: 11.5682,
        startLongitude: 104.8921,
        startSelfiePath: '/tmp/start.jpg',
      );

      await BranchRouteStorage.saveActiveRoute(route);
      final active = await BranchRouteStorage.getActiveRoute();
      expect(active, isNotNull);
      expect(active!.id, equals('route_202'));
      expect(active.status, equals('processing'));
      expect(active.startLatitude, equals(11.5682));

      // 3. Add intermediate checkpoint during mission
      final cp = RouteCheckpoint(
        id: 'cp_202_1',
        branchName: 'សាខាទី២ - សែនសុខ (Sen Sok)',
        arrivedAt: DateTime.now(),
        latitude: 11.5950,
        longitude: 104.8820,
        notes: 'បានថតរូបផលិតផលរួចរាល់',
        photoPaths: ['/tmp/prod1.jpg'],
      );

      final updatedRoute = active.copyWith(checkpoints: [cp]);
      await BranchRouteStorage.saveActiveRoute(updatedRoute);

      final activeWithCp = await BranchRouteStorage.getActiveRoute();
      expect(activeWithCp!.checkpoints.length, equals(1));
      expect(activeWithCp.checkpoints.first.branchName, contains('សែនសុខ'));

      // 4. Complete route: status becomes 'completed', clear active, archive to history
      final completedRoute = activeWithCp.copyWith(
        status: 'completed',
        endTime: DateTime.now().add(const Duration(minutes: 50)),
        endLatitude: 11.5952,
        endLongitude: 104.8822,
        endSelfiePath: '/tmp/end.jpg',
        finalSummary: 'បានបញ្ចប់គ្រប់គោលដៅ',
        totalMinutes: 50,
      );

      await BranchRouteStorage.saveToHistory(completedRoute);
      await BranchRouteStorage.clearActiveRoute();

      // Verify active is now null
      expect(await BranchRouteStorage.getActiveRoute(), isNull);

      // Verify history contains completed route
      final history = await BranchRouteStorage.getRouteHistory();
      expect(history.length, equals(1));
      expect(history.first.id, equals('route_202'));
      expect(history.first.isCompleted, isTrue);
      expect(history.first.checkpoints.length, equals(1));
      expect(history.first.finalSummary, equals('បានបញ្ចប់គ្រប់គោលដៅ'));
    });

    test('history pruning preserves routes waiting for evidence sync',
        () async {
      final now = DateTime.now();
      final routes = [
        for (var i = 0; i < 50; i++)
          BranchRoute(
            id: 'synced_$i',
            purpose: 'Completed route',
            originBranch: 'Origin',
            targetBranches: const [],
            status: 'completed',
            startTime: now.subtract(Duration(days: i + 1)),
            isSynced: true,
          ),
        BranchRoute(
          id: 'pending_evidence',
          purpose: 'Pending route',
          originBranch: 'Origin',
          targetBranches: const [],
          status: 'completed',
          startTime: now.subtract(const Duration(days: 60)),
        ),
      ];
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        BranchRouteStorage.historyKey,
        routes.map((route) => route.toJson()).toList(),
      );

      await BranchRouteStorage.saveToHistory(
        BranchRoute(
          id: 'new_synced',
          purpose: 'New completed route',
          originBranch: 'Origin',
          targetBranches: const [],
          status: 'completed',
          startTime: now,
          isSynced: true,
        ),
      );

      final history = await BranchRouteStorage.getRouteHistory();
      expect(history.any((route) => route.id == 'pending_evidence'), isTrue);
      expect(history.length, 50);
    });

    testWidgets(
        'BranchMissionEditor renders Stage 1 start view with server time and clean UI',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('ចាប់ផ្តើមបេសកកម្មតាមសាខា'), findsOneWidget);
      expect(find.text('ប្រភេទនៃការចេញដំណើរ (Mission Type) *'), findsOneWidget);
      expect(find.text('🔄 ចេញក្រៅ & វិលត្រឡប់'), findsOneWidget);
      expect(find.text('ណែនាំ ⭐'), findsOneWidget);
      expect(find.text('🚗 បេសកកម្មចល័ត'), findsOneWidget);
      expect(find.text('គោលបំណងបេសកកម្ម (Mission Purpose) *'), findsOneWidget);
      expect(find.text('សាខាចេញដំណើរ (Auto Branch)'), findsOneWidget);
      expect(find.text('ម៉ោងចេញដំណើរ (Server Time)'), findsOneWidget);
      expect(find.text('Server Time'), findsOneWidget);
      expect(find.text('ចេញក្រៅ'), findsOneWidget);

      // Verify Mandatory Selfie field is removed from form
      expect(find.text('ថតរូប Selfie ផ្ទាល់ (Front Camera)'), findsNothing);
      expect(
          find.text('ថតរូប Selfie ចេញដំណើរ (Mandatory Selfie)'), findsNothing);

      // Verify Purpose rich toolbar items (Image, File, Emoji, Link)
      expect(find.text('រូបភាព'), findsOneWidget);
      expect(find.text('ឯកសារ'), findsOneWidget);
      expect(find.text('Emoji'), findsOneWidget);
      expect(find.text('តំណភ្ជាប់'), findsOneWidget);

      // Verify Departure Time is read-only (no edit button)
      expect(find.text('កែប្រែ'), findsNothing);

      // Verify Target Branches is hidden
      expect(find.text('សាខាគោលដៅគ្រោងទុក (Target Branches)'), findsNothing);

      // Verify GPS status is hidden (runs in background)
      expect(find.text('កំពុងចាប់ទីតាំង GPS...'), findsNothing);
      expect(
          find.text('GPS ដំណើរការស្វ័យប្រវត្តក្នុង background'), findsNothing);
    });

    testWidgets('BranchMissionEditor inserts emoji into mission purpose',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      // Tap emoji toolbar button to reveal tray
      await tester.tap(find.text('Emoji'));
      await tester.pumpAndSettle();

      expect(find.text('📍'), findsOneWidget);
      await tester.tap(find.text('📍'));
      await tester.pumpAndSettle();

      expect(find.text('📍'), findsWidgets);
    });

    testWidgets(
        'BranchMissionEditor validates mission purpose before launching selfie and starting',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      // Tap start button while purpose is empty
      await tester.tap(find.text('ចេញក្រៅ'));
      await tester.pumpAndSettle();

      expect(find.text('សូមបញ្ចូលគោលបំណងបេសកកម្ម!'), findsOneWidget);
    });

    testWidgets(
        'BranchMissionEditor renders Stage 2 processing view when active route is in transit (Departed)',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_proc_1',
        purpose: 'ថតរូបផ្សព្វផ្សាយសាខា',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: ['សាខាទី២ - សែនសុខ (Sen Sok)'],
        status: 'processing',
        startTime: DateTime.now().subtract(const Duration(minutes: 15)),
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('បេសកកម្មកំពុងដំណើរការ'), findsOneWidget);
      expect(find.text('បេសកកម្មកំពុងដំណើរការ (Processing)'), findsOneWidget);
      expect(find.text('ថតរូបផ្សព្វផ្សាយសាខា'), findsOneWidget);
      // When departed, "មកដល់សាខា" is allowed at bottom, and "បញ្ចប់" at top-right
      expect(find.text('មកដល់សាខា (Arrive at Branch)'), findsOneWidget);
      expect(find.text('បញ្ចប់'), findsOneWidget);
      expect(find.text('ចេញបន្ត (Depart)'), findsNothing);
      expect(
          find.textContaining(
              'កំពុងធ្វើដំណើរ (ចេញពី៖ សាខាទី១ - ទួលគោក (Toul Kork))'),
          findsOneWidget);

      // Verify mission cannot be cancelled (no cancel button)
      expect(find.byIcon(Icons.cancel_outlined), findsNothing);
      expect(find.text('លុបចោលបេសកកម្ម'), findsNothing);
    });

    testWidgets(
        'BranchMissionEditor arrival sheet displays system branches, other option, and mandatory selfie',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_proc_arrival_test',
        purpose: 'ចុះថតរូប',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: [],
        status: 'processing',
        startTime: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();
      expect(BranchRouteTrackerService.instance.isTracking.value, isTrue);

      // Tap arrival button to open arrival sheet modal
      await tester.tap(find.text('មកដល់សាខា (Arrive at Branch)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('មកដល់សាខា (Arrival Check-in)'), findsOneWidget);
      expect(find.text('សាខាដែលបានមកដល់ (Arrived Branch) *'), findsOneWidget);
      // No separate work photo & selfie field shown on form
      expect(find.text('រូបភាពភស្តុតាងការងារ / Selfie (Work Photo & Selfie) *'),
          findsNothing);
      expect(find.text('ថតរូប Selfie មកដល់សាខា (Mandatory Selfie) *'),
          findsNothing);
      // Save button directly initiates selfie and saves check-in
      expect(find.text('រក្សាទុក Check-in'), findsOneWidget);
    });

    testWidgets(
        'BranchMissionEditor supports asModal rendering with drag handle and close button',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_modal_test',
        purpose: 'ការងារចល័ត',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: [],
        status: 'processing',
        startTime: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi(), asModal: true),
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.text('បេសកកម្មកំពុងដំណើរការ'), findsOneWidget);
      // Still can't cancel
      expect(find.byIcon(Icons.cancel_outlined), findsNothing);
    });

    testWidgets(
        'BranchMissionEditor renders Stage 2 processing view when arrived at branch',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_proc_2',
        purpose: 'ថតរូបផ្សព្វផ្សាយសាខា',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: ['សាខាទី២ - សែនសុខ (Sen Sok)'],
        status: 'processing',
        startTime: DateTime.now().subtract(const Duration(minutes: 40)),
        checkpoints: [
          RouteCheckpoint(
            id: 'cp_arr_1',
            branchName: 'សាខាទី២ - សែនសុខ (Sen Sok)',
            actionType: 'arrival',
            arrivedAt: DateTime.now().subtract(const Duration(minutes: 20)),
            notes: 'បានមកដល់សាខាសែនសុខ',
          ),
        ],
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('បេសកកម្មកំពុងដំណើរការ'), findsOneWidget);
      expect(find.textContaining('បានមកដល់៖ សាខាទី២ - សែនសុខ (Sen Sok)'),
          findsOneWidget);
      // When arrived, user can depart to next branch or finish mission at top-right
      expect(find.text('ចេញបន្ត (Depart)'), findsOneWidget);
      expect(find.text('បញ្ចប់'), findsOneWidget);
      expect(find.text('មកដល់សាខា (Arrive at Branch)'), findsNothing);
      // Checkpoint card tag
      expect(find.text('មកដល់'), findsOneWidget);
      expect(find.text('បានមកដល់សាខាសែនសុខ'), findsOneWidget);
    });

    test(
        'BranchRoute strict sequential state machine (ចេញ -> មកដល់ -> ចេញ -> បញ្ចប់)',
        () {
      final startTime = DateTime.now().subtract(const Duration(hours: 1));
      // 1. Mission starts: employee departs from origin
      var route = BranchRoute(
        id: 'route_sm_1',
        purpose: 'ការងារចល័ត',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: [],
        status: 'processing',
        startTime: startTime,
      );

      expect(route.latestAction, equals('departure'));
      expect(route.isDeparted, isTrue);
      expect(route.isArrived, isFalse);
      expect(route.currentBranchName, equals('សាខាទី១ - ទួលគោក (Toul Kork)'));
      expect(route.isProcessing, isTrue); // runs indefinitely without finish

      // 2. Next action MUST be Arrival
      final arr1 = RouteCheckpoint(
        id: 'cp_1',
        branchName: 'សាខាទី២ - សែនសុខ (Sen Sok)',
        actionType: 'arrival',
        arrivedAt: startTime.add(const Duration(minutes: 25)),
      );
      route = route.copyWith(checkpoints: [...route.checkpoints, arr1]);

      expect(route.latestAction, equals('arrival'));
      expect(route.isDeparted, isFalse);
      expect(route.isArrived, isTrue);
      expect(route.currentBranchName, equals('សាខាទី២ - សែនសុខ (Sen Sok)'));

      // 3. Employee departs from Sen Sok to next branch
      final dep1 = RouteCheckpoint(
        id: 'cp_2',
        branchName: 'សាខាទី២ - សែនសុខ (Sen Sok)',
        actionType: 'departure',
        arrivedAt: startTime.add(const Duration(minutes: 50)),
      );
      route = route.copyWith(checkpoints: [...route.checkpoints, dep1]);

      expect(route.latestAction, equals('departure'));
      expect(route.isDeparted, isTrue);
      expect(route.isArrived, isFalse);
      expect(route.currentBranchName, equals('សាខាទី២ - សែនសុខ (Sen Sok)'));

      // 4. Employee arrives at Chbar Ampov
      final arr2 = RouteCheckpoint(
        id: 'cp_3',
        branchName: 'សាខាទី៣ - ច្បារអំពៅ (Chbar Ampov)',
        actionType: 'arrival',
        arrivedAt: startTime.add(const Duration(minutes: 80)),
      );
      route = route.copyWith(checkpoints: [...route.checkpoints, arr2]);

      expect(route.latestAction, equals('arrival'));
      expect(route.isDeparted, isFalse);
      expect(route.isArrived, isTrue);
      expect(
          route.currentBranchName, equals('សាខាទី៣ - ច្បារអំពៅ (Chbar Ampov)'));

      // 5. Still processing indefinitely until finish is triggered
      expect(route.isProcessing, isTrue);
      expect(route.isCompleted, isFalse);
    });

    testWidgets(
        'BranchMissionEditor auto-selects origin branch from system preferences',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_branch', 'Sen Sok');
      await prefs.setStringList('system_branch_names', ['Sen Sok', 'BKK']);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('ប្រព័ន្ធកំណត់ស្វ័យប្រវត្តិ'), findsOneWidget);
      expect(find.text('Sen Sok'), findsOneWidget);
    });

    testWidgets(
        'BranchMissionEditor toggles between Mode 1 (Round Trip) and Mode 2 (Multi-Branch)',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      // Initially Round-trip (Recommended) is selected
      expect(find.text('ចេញក្រៅ'), findsOneWidget);
      expect(find.text('ចាប់ផ្តើមបេសកកម្ម'), findsNothing);

      // Tap Mode 2 (Multi-Branch) card
      await tester.tap(find.text('🚗 បេសកកម្មចល័ត'));
      await tester.pumpAndSettle();

      // Button updates to Multi-Branch label
      expect(find.text('ចាប់ផ្តើមបេសកកម្ម'), findsOneWidget);
      expect(find.text('ចេញក្រៅ'), findsNothing);

      // Tap Mode 1 (Round-trip) card again
      await tester.tap(find.text('🔄 ចេញក្រៅ & វិលត្រឡប់'));
      await tester.pumpAndSettle();

      // Button toggles back to Round-trip label
      expect(find.text('ចេញក្រៅ'), findsOneWidget);
      expect(find.text('ចាប់ផ្តើមបេសកកម្ម'), findsNothing);
    });

    testWidgets(
        'BranchMissionEditor renders Mode 1 (Round Trip) Stage 2 processing view and 1-click return button',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_round_trip_1',
        purpose: 'ចេញទៅទិញសម្ភារៈការិយាល័យ និងជួបភ្ញៀវ',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: [],
        status: 'processing',
        missionMode: 'round_trip',
        startTime: DateTime.now().subtract(const Duration(minutes: 25)),
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('🔄 កំពុងបំពេញការងារក្រៅ (Out on Errands)'),
          findsOneWidget);
      expect(find.textContaining('ចេញពី៖ សាខាទី១ - ទួលគោក (Toul Kork)'),
          findsWidgets);
      expect(
          find.textContaining(
              'គោលដៅ៖ ត្រឡប់មក សាខាទី១ - ទួលគោក (Toul Kork) វិញ'),
          findsOneWidget);
      expect(find.text('ត្រឡប់មកដល់ហាងវិញ'), findsOneWidget);

      // In Round Trip mode, multi-branch checkpoint buttons are not shown
      expect(find.text('មកដល់សាខា (Arrive at Branch)'), findsNothing);
      expect(find.text('ចេញបន្ត (Depart)'), findsNothing);
    });

    testWidgets(
        'BranchMissionEditor allows direct Finish (បញ្ចប់) from top-right action button',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_arrive_finish_test',
        purpose: 'ចុះដឹកជញ្ជូនឯកសារទៅសាខាបឹងកេងកង',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: ['សាខាទី៤ - បឹងកេងកង (BKK)'],
        status: 'processing',
        missionMode: 'multi_branch',
        startTime: DateTime.now().subtract(const Duration(minutes: 30)),
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      // Tap top-right "បញ្ចប់"
      expect(find.text('បញ្ចប់'), findsOneWidget);
      await tester.tap(find.text('បញ្ចប់'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Verify completion sheet opens with destination branch dropdown and selfie for transit
      expect(find.text('បញ្ចប់បេសកកម្ម (Complete Route)'), findsOneWidget);
      expect(
          find.text('សាខាបញ្ចប់ (Final Destination Branch) *'), findsOneWidget);
      expect(find.text('បញ្ចប់បេសកកម្ម'), findsOneWidget);
    });

    testWidgets(
        'BranchMissionEditor smart finish when arrived reuses arrival selfie without duplicate dropdown or camera',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_arrived_smart_finish_test',
        purpose: 'ចុះជួបអតិថិជននៅសាខាចំការមន',
        originBranch: 'សាខាចម្បង',
        targetBranches: ['សាខាចំការមន'],
        status: 'processing',
        missionMode: 'multi_branch',
        startTime: DateTime.now().subtract(const Duration(minutes: 45)),
        checkpoints: [
          RouteCheckpoint(
            id: 'cp_arrived_1',
            branchName: 'សាខាចំការមន',
            actionType: 'arrival',
            arrivedAt: DateTime.now().subtract(const Duration(minutes: 10)),
            photoPaths: ['/tmp/dummy_arrival_selfie.jpg'],
          ),
        ],
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: BranchMissionEditor(api: DailyRecordsApi()),
      ));
      await tester.pumpAndSettle();

      // Tap top-right "បញ្ចប់"
      expect(find.text('បញ្ចប់'), findsOneWidget);
      await tester.tap(find.text('បញ្ចប់'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Verify smart finish UI: shows arrived branch without dropdown, no redundant camera prompt
      expect(find.text('បញ្ចប់បេសកកម្ម (Complete Route)'), findsOneWidget);
      expect(find.text('សាខាបញ្ចប់ (បានមកដល់រួចរាល់)'), findsOneWidget);
      expect(find.text('Check-in រួច'), findsOneWidget);
      expect(find.text('បញ្ចប់បេសកកម្មឥឡូវនេះ'), findsOneWidget);

      // Verify no duplicate dropdown or duplicate camera button
      expect(
          find.text('សាខាបញ្ចប់ (Final Destination Branch) *'), findsNothing);
      expect(find.text('បញ្ចប់បេសកកម្ម'), findsNothing);
    });

    testWidgets(
        'CreateRecordButton hosts DedicatedMissionFloatingButton directly above it',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          floatingActionButton: const CreateRecordButton(),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Verify Dedicated button is rendered directly above the Quick Create FAB
      expect(find.text('ចេញក្រៅ'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsOneWidget);
    });

    testWidgets(
        'DedicatedMissionFloatingButton renders idle button and opens mission modal',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          floatingActionButton:
              DedicatedMissionFloatingButton(api: DailyRecordsApi()),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('ចេញក្រៅ'), findsOneWidget);
      expect(find.byIcon(Icons.alt_route_rounded), findsOneWidget);

      await tester.tap(find.text('ចេញក្រៅ'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('ចាប់ផ្តើមបេសកកម្មតាមសាខា'), findsOneWidget);
    });

    testWidgets(
        'DedicatedMissionFloatingButton renders live tracking pill when mission active',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final active = BranchRoute(
        id: 'route_pill_test',
        purpose: 'ចេញទៅទិញសម្ភារៈ',
        originBranch: 'សាខាទី១ - ទួលគោក (Toul Kork)',
        targetBranches: [],
        status: 'processing',
        missionMode: 'round_trip',
        startTime: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      await BranchRouteStorage.saveActiveRoute(active);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          floatingActionButton:
              DedicatedMissionFloatingButton(api: DailyRecordsApi()),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.textContaining('ការងារក្រៅ'), findsOneWidget);
      expect(find.byIcon(Icons.replay_circle_filled_rounded), findsOneWidget);

      // Tapping pill opens active mission modal
      await tester.tap(find.byIcon(Icons.replay_circle_filled_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('បេសកកម្មកំពុងដំណើរការ'), findsOneWidget);
      expect(find.text('ត្រឡប់មកដល់ហាងវិញ'), findsOneWidget);
    });
  });
}
