import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'firebase_options.dart';
import 'models/clinical_encounter.dart';
import 'screens/doctor_login_screen.dart';
import 'utils/csv_exporter.dart';
import 'utils/pdf_report_downloader.dart';
import 'utils/responsive_breakpoints.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
  } catch (e) {
    debugPrint('[FirebaseWeb] Initialization note: $e');
  }

  runApp(const MediScanAdminWebApp());
}

class MediScanAdminWebApp extends StatelessWidget {
  const MediScanAdminWebApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MediScanAI — Clinical Portal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Inter',
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF004D40),
          primary: const Color(0xFF004D40),
          secondary: const Color(0xFF00796B),
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          color: Colors.white,
        ),
        appBarTheme: const AppBarTheme(
          elevation: 0,
          backgroundColor: Colors.white,
          foregroundColor: Color(0xFF0F172A),
          surfaceTintColor: Colors.transparent,
        ),
      ),
      home: StreamBuilder<User?>(
        stream: Firebase.apps.isNotEmpty
            ? FirebaseAuth.instance.authStateChanges()
            : const Stream.empty(),
        builder: (context, authSnapshot) {
          if (authSnapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              backgroundColor: Color(0xFFF8FAFC),
              body: Center(
                child: CircularProgressIndicator(color: Color(0xFF004D40)),
              ),
            );
          }
          if (authSnapshot.hasData && authSnapshot.data != null) {
            return const ClinicalDashboardPage();
          }
          return const DoctorLoginScreen();
        },
      ),
    );
  }
}

class ClinicalDashboardPage extends StatefulWidget {
  const ClinicalDashboardPage({super.key});

  @override
  State<ClinicalDashboardPage> createState() => _ClinicalDashboardPageState();
}

class _ClinicalDashboardPageState extends State<ClinicalDashboardPage>
    with SingleTickerProviderStateMixin {
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  String _searchQuery = '';
  String _riskFilter = 'All'; // All, High, Moderate, Low
  String _statusFilter = 'All'; // All, Pending Review, Reviewed
  final TextEditingController _searchController = TextEditingController();
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        // Real-time stream from skin_triage_reports collection ordered by timestamp descending
        stream: _firestore
            .collection('skin_triage_reports')
            .orderBy('timestamp', descending: true)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugPrint('[AdminWeb] Firestore Stream Error: ${snapshot.error}');
          }

          final docs = snapshot.data?.docs ?? [];
          final encounters = docs.map((doc) {
            return ClinicalEncounter.fromFirestore(doc.id, doc.data());
          }).toList();

          // Ensure sorting newest first as a safeguard
          encounters.sort((a, b) => b.createdAt.compareTo(a.createdAt));

          final filteredEncounters = encounters.where((e) {
            final query = _searchQuery.trim().toLowerCase();
            final matchesSearch = query.isEmpty ||
                e.id.toLowerCase().contains(query) ||
                e.conditionName.toLowerCase().contains(query) ||
                e.friendlyName.toLowerCase().contains(query) ||
                e.symptoms.toLowerCase().contains(query) ||
                (e.anatomicalLocation?.toLowerCase().contains(query) ?? false);

            final matchesRisk = _riskFilter == 'All' ||
                e.riskLevel.toLowerCase().contains(_riskFilter.toLowerCase());

            final matchesStatus = _statusFilter == 'All' ||
                e.status.toLowerCase() == _statusFilter.toLowerCase();

            return matchesSearch && matchesRisk && matchesStatus;
          }).toList();

          // Calculate 4 KPI metrics
          final totalCount = encounters.length;
          final highRiskCount = encounters
              .where((e) => e.riskLevel.toLowerCase().contains('high'))
              .length;
          final moderateRiskCount = encounters
              .where((e) => e.riskLevel.toLowerCase().contains('mod'))
              .length;
          final lowRiskCount = encounters
              .where((e) =>
                  e.riskLevel.toLowerCase().contains('low') ||
                  e.riskLevel.toLowerCase().contains('normal'))
              .length;

          // Urgent High-Risk cases pending review
          final urgentPendingCount = encounters.where((e) {
            final r = e.riskLevel.toLowerCase();
            final isHigh = r.contains('high') || r.contains('critical');
            return isHigh && e.status.toLowerCase() == 'pending review';
          }).length;

          final isDesktop =
              Responsive.isDesktopWidth(MediaQuery.sizeOf(context).width);
          final isMobile =
              Responsive.isMobileWidth(MediaQuery.sizeOf(context).width);
          final hPadding = isMobile ? 12.0 : 24.0;

          return Column(
            children: [
              _buildTopHeader(context, snapshot.connectionState),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: hPadding,
                          vertical: isMobile ? 14.0 : 20.0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Urgent High-Risk Alert Banner
                            if (urgentPendingCount > 0)
                              _buildUrgentAlertBanner(urgentPendingCount),
                            // 4 KPI Summary Cards
                            _buildKpiSection(
                              totalCount: totalCount,
                              highRiskCount: highRiskCount,
                              moderateRiskCount: moderateRiskCount,
                              lowRiskCount: lowRiskCount,
                            ),
                            const SizedBox(height: 16),
                            // Condition Distribution Summary Strip
                            _buildConditionDistribution(encounters),
                            const SizedBox(height: 20),
                            // Filter & Search Controls
                            _buildFilterBar(filteredEncounters),
                          ],
                        ),
                      ),
                    ),
                    if (snapshot.hasError)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24.0),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: Color(0xFFDC2626),
                                  size: 48,
                                ),
                                const SizedBox(height: 16),
                                const Text(
                                  'Firestore Connection Notice',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '${snapshot.error}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF64748B),
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else if (snapshot.connectionState == ConnectionState.waiting &&
                        encounters.isEmpty)
                      const SliverFillRemaining(
                        child: Center(
                          child: CircularProgressIndicator(
                            color: Color(0xFF004D40),
                          ),
                        ),
                      )
                    else if (filteredEncounters.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _buildEmptyState(encounters.isEmpty),
                      )
                    else
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: hPadding,
                            vertical: 8.0,
                          ),
                          child: isDesktop
                              ? _buildClinicalDataTable(filteredEncounters)
                              : _buildAdaptiveEncounterCards(filteredEncounters),
                        ),
                      ),
                    const SliverToBoxAdapter(
                      child: SizedBox(height: 48),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // Header: Logo, Title "MediScanAI — Clinical Portal", Live Sync badge with pulsing dot, Doctor profile
  Widget _buildTopHeader(BuildContext context, ConnectionState connState) {
    final isLive = connState == ConnectionState.active;
    final userEmail =
        FirebaseAuth.instance.currentUser?.email ?? 'Attending Clinician';
    final initial = userEmail.isNotEmpty ? userEmail[0].toUpperCase() : 'D';

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = Responsive.isMobileWidth(constraints.maxWidth);
        final isTablet = Responsive.isTabletWidth(constraints.maxWidth);

        if (isMobile) {
          // Mobile (< 650px): Two-tier compact header
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
              boxShadow: [
                BoxShadow(
                  color: Color(0x0A000000),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF004D40), Color(0xFF00796B)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.health_and_safety_rounded,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'MediScanAI',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.2,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _buildPulsingSyncBadge(isLive),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: 'Sign Out',
                      child: InkWell(
                        onTap: () async => await FirebaseAuth.instance.signOut(),
                        borderRadius: BorderRadius.circular(16),
                        child: const Padding(
                          padding: EdgeInsets.all(6.0),
                          child: Icon(
                            Icons.logout_rounded,
                            size: 19,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      decoration: const BoxDecoration(
                        color: Color(0xFF004D40),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        userEmail,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }

        if (isTablet) {
          // Tablet (650px – 1050px): Compact horizontal header with truncated email
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
              boxShadow: [
                BoxShadow(
                  color: Color(0x0A000000),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 12.0),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF004D40), Color(0xFF00796B)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.health_and_safety_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                const Flexible(
                  child: Text(
                    'MediScanAI',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Spacer(),
                _buildPulsingSyncBadge(isLive),
                const SizedBox(width: 10),
                Container(
                  constraints: const BoxConstraints(maxWidth: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: const BoxDecoration(
                          color: Color(0xFF004D40),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          initial,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          userEmail,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () async => await FirebaseAuth.instance.signOut(),
                        borderRadius: BorderRadius.circular(12),
                        child: const Padding(
                          padding: EdgeInsets.all(2.0),
                          child: Icon(
                            Icons.logout_rounded,
                            size: 15,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        // Desktop (>= 1050px): Full horizontal header
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            boxShadow: [
              BoxShadow(
                color: Color(0x0A000000),
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 14.0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF004D40), Color(0xFF00796B)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF004D40).withValues(alpha: 0.2),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.health_and_safety_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'MediScanAI — Clinical Portal',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                      letterSpacing: -0.2,
                    ),
                  ),
                  Text(
                    'MediScanAI Neural Edge-AI Diagnostic Center',
                    style: TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              _buildPulsingSyncBadge(isLive),
              const SizedBox(width: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: const BoxDecoration(
                        color: Color(0xFF004D40),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      userEmail,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'Sign Out',
                      child: InkWell(
                        onTap: () async => await FirebaseAuth.instance.signOut(),
                        borderRadius: BorderRadius.circular(16),
                        child: const Padding(
                          padding: EdgeInsets.all(4.0),
                          child: Icon(
                            Icons.logout_rounded,
                            size: 16,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // Pulsing Live Sync Badge helper
  Widget _buildPulsingSyncBadge(bool isLive) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isLive ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
        border: Border.all(
          color: isLive ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A),
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, _) {
              final scale = 0.85 + (0.35 * _pulseController.value);
              final alpha = 0.4 + (0.6 * _pulseController.value);
              return Stack(
                alignment: Alignment.center,
                children: [
                  Transform.scale(
                    scale: scale * 1.6,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: isLive
                            ? const Color(0xFF10B981).withValues(alpha: alpha * 0.35)
                            : const Color(0xFFF59E0B).withValues(alpha: alpha * 0.35),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: isLive
                          ? const Color(0xFF10B981)
                          : const Color(0xFFF59E0B),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(width: 6),
          Text(
            isLive ? 'Live Sync' : 'Connecting...',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: isLive
                  ? const Color(0xFF065F46)
                  : const Color(0xFF92400E),
            ),
          ),
        ],
      ),
    );
  }

  // Urgent High-Risk Alert Banner (shown when cases await review)
  Widget _buildUrgentAlertBanner(int urgentCount) {
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFCA5A5), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFDC2626).withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: const BoxDecoration(
              color: Color(0xFFDC2626),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.warning_amber_rounded,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              'Urgent Triage Alert: $urgentCount High-Risk Case${urgentCount > 1 ? "s" : ""} Awaiting Review',
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF991B1B),
              ),
            ),
          ),
          ElevatedButton.icon(
            onPressed: () {
              setState(() {
                _riskFilter = 'High';
                _statusFilter = 'Pending Review';
              });
            },
            icon: const Icon(Icons.filter_list_rounded, size: 16),
            label: const Text('View Urgent'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Compact, clean Condition Distribution Breakdown Strip
  Widget _buildConditionDistribution(List<ClinicalEncounter> encounters) {
    if (encounters.isEmpty) return const SizedBox.shrink();

    final Map<String, int> counts = {};
    for (final e in encounters) {
      final name = e.conditionName.trim().isNotEmpty
          ? e.conditionName.trim()
          : 'Clinical Lesion';
      counts[name] = (counts[name] ?? 0) + 1;
    }

    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.donut_small_rounded,
            size: 18,
            color: Color(0xFF004D40),
          ),
          const SizedBox(width: 8),
          const Text(
            'Top Conditions: ',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: Color(0xFF334155),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: sorted.take(6).map((entry) {
                  final isSelected =
                      _searchQuery.toLowerCase() == entry.key.toLowerCase();
                  return Padding(
                    padding: const EdgeInsets.only(right: 8.0),
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          if (isSelected) {
                            _searchQuery = '';
                            _searchController.clear();
                          } else {
                            _searchQuery = entry.key;
                            _searchController.text = entry.key;
                          }
                        });
                      },
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFF004D40)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isSelected
                                ? const Color(0xFF004D40)
                                : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              entry.key,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: isSelected
                                    ? Colors.white
                                    : const Color(0xFF1E293B),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? Colors.white.withValues(alpha: 0.25)
                                    : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${entry.value}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: isSelected
                                      ? Colors.white
                                      : const Color(0xFF475569),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 4 Animated KPI Summary Cards with counting numbers & hover elevation
  Widget _buildKpiSection({
    required int totalCount,
    required int highRiskCount,
    required int moderateRiskCount,
    required int lowRiskCount,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isMobile = Responsive.isMobileWidth(width);
        final isDesktop = Responsive.isDesktopWidth(width);
        final int columns = isDesktop ? 4 : 2;

        final spacing = isMobile ? 10.0 : 16.0;
        final cardWidth = (width - (spacing * (columns - 1))) / columns;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            _InteractiveStatCard(
              title: 'Total Encounters',
              value: totalCount,
              subtitle: 'Real-time synchronized reports',
              icon: Icons.assignment_outlined,
              iconColor: const Color(0xFF004D40),
              bgColor: const Color(0xFFE0F2F1),
              width: cardWidth,
              isCompact: isMobile,
            ),
            _InteractiveStatCard(
              title: 'High Risk / Critical',
              value: highRiskCount,
              subtitle: 'Urgent cases requiring review',
              icon: Icons.warning_amber_rounded,
              iconColor: const Color(0xFFDC2626),
              bgColor: const Color(0xFFFEE2E2),
              width: cardWidth,
              isCompact: isMobile,
            ),
            _InteractiveStatCard(
              title: 'Moderate Risk',
              value: moderateRiskCount,
              subtitle: 'Cases needing clinical monitoring',
              icon: Icons.info_outline,
              iconColor: const Color(0xFFD97706),
              bgColor: const Color(0xFFFEF3C7),
              width: cardWidth,
              isCompact: isMobile,
            ),
            _InteractiveStatCard(
              title: 'Low Risk / Normal',
              value: lowRiskCount,
              subtitle: 'Routine surveillance cases',
              icon: Icons.check_circle_outline,
              iconColor: const Color(0xFF059669),
              bgColor: const Color(0xFFD1FAE5),
              width: cardWidth,
              isCompact: isMobile,
            ),
          ],
        );
      },
    );
  }

  // Responsive Search, Filter Chips & CSV Export Toolbar
  Widget _buildFilterBar(List<ClinicalEncounter> encountersToExport) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 1050;

        if (isNarrow) {
          // Mobile & Tablet (< 1050px): Structured 3-row layout with horizontally scrollable filter strip
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Row 1: Full-width search bar
                SizedBox(
                  height: 40,
                  child: TextField(
                    controller: _searchController,
                    onChanged: (val) => setState(() => _searchQuery = val),
                    decoration: InputDecoration(
                      hintText: 'Search condition, symptoms, or ID...',
                      hintStyle:
                          const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                      prefixIcon: const Icon(Icons.search,
                          size: 18, color: Color(0xFF94A3B8)),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 12),
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: Color(0xFF004D40)),
                      ),
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(height: 10),
                // Row 2: Horizontally scrollable Risk & Status filter chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Text(
                        'Risk: ',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(width: 4),
                      _buildChoiceChip('All', _riskFilter,
                          (v) => setState(() => _riskFilter = v)),
                      const SizedBox(width: 4),
                      _buildChoiceChip(
                        'High',
                        _riskFilter,
                        (v) => setState(() => _riskFilter = v),
                        color: const Color(0xFFDC2626),
                      ),
                      const SizedBox(width: 4),
                      _buildChoiceChip(
                        'Moderate',
                        _riskFilter,
                        (v) => setState(() => _riskFilter = v),
                        color: const Color(0xFFD97706),
                      ),
                      const SizedBox(width: 4),
                      _buildChoiceChip(
                        'Low',
                        _riskFilter,
                        (v) => setState(() => _riskFilter = v),
                        color: const Color(0xFF059669),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        width: 1,
                        height: 20,
                        color: const Color(0xFFE2E8F0),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Status: ',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(width: 4),
                      _buildChoiceChip('All', _statusFilter,
                          (v) => setState(() => _statusFilter = v)),
                      const SizedBox(width: 4),
                      _buildChoiceChip(
                        'Pending Review',
                        _statusFilter,
                        (v) => setState(() => _statusFilter = v),
                      ),
                      const SizedBox(width: 4),
                      _buildChoiceChip(
                        'Reviewed',
                        _statusFilter,
                        (v) => setState(() => _statusFilter = v),
                        color: const Color(0xFF059669),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // Row 3: Export CSV Button
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      if (encountersToExport.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content:
                                Text('No encounters available to export.'),
                          ),
                        );
                        return;
                      }
                      final csv = CsvExporter.generateCsv(encountersToExport);
                      CsvExporter.downloadCsv(csv);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Exported ${encountersToExport.length} clinical records to CSV.',
                          ),
                          backgroundColor: const Color(0xFF004D40),
                        ),
                      );
                    },
                    icon: const Icon(Icons.file_download_outlined, size: 16),
                    label: const Text('Export CSV'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF004D40),
                      side: const BorderSide(
                          color: Color(0xFF004D40), width: 1.2),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        // Desktop (>= 1050px): Single horizontal row
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              // Search Field
              SizedBox(
                width: 280,
                height: 40,
                child: TextField(
                  controller: _searchController,
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: InputDecoration(
                    hintText: 'Search condition, symptoms, or ID...',
                    hintStyle:
                        const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                    prefixIcon: const Icon(Icons.search,
                        size: 18, color: Color(0xFF94A3B8)),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12),
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFF004D40)),
                    ),
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 14),
              // Risk Level Filter Chips (Default: All)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Risk: ',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _buildChoiceChip('All', _riskFilter,
                      (v) => setState(() => _riskFilter = v)),
                  const SizedBox(width: 6),
                  _buildChoiceChip(
                    'High',
                    _riskFilter,
                    (v) => setState(() => _riskFilter = v),
                    color: const Color(0xFFDC2626),
                  ),
                  const SizedBox(width: 6),
                  _buildChoiceChip(
                    'Moderate',
                    _riskFilter,
                    (v) => setState(() => _riskFilter = v),
                    color: const Color(0xFFD97706),
                  ),
                  const SizedBox(width: 6),
                  _buildChoiceChip(
                    'Low',
                    _riskFilter,
                    (v) => setState(() => _riskFilter = v),
                    color: const Color(0xFF059669),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              // Review Status Filter Chips (Default: All)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Status: ',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _buildChoiceChip('All', _statusFilter,
                      (v) => setState(() => _statusFilter = v)),
                  const SizedBox(width: 6),
                  _buildChoiceChip(
                    'Pending Review',
                    _statusFilter,
                    (v) => setState(() => _statusFilter = v),
                  ),
                  const SizedBox(width: 6),
                  _buildChoiceChip(
                    'Reviewed',
                    _statusFilter,
                    (v) => setState(() => _statusFilter = v),
                    color: const Color(0xFF059669),
                  ),
                ],
              ),
              const Spacer(),
              // Export CSV Button
              OutlinedButton.icon(
                onPressed: () {
                  if (encountersToExport.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('No encounters available to export.'),
                      ),
                    );
                    return;
                  }
                  final csv = CsvExporter.generateCsv(encountersToExport);
                  CsvExporter.downloadCsv(csv);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Exported ${encountersToExport.length} clinical records to CSV.',
                      ),
                      backgroundColor: const Color(0xFF004D40),
                    ),
                  );
                },
                icon: const Icon(Icons.file_download_outlined, size: 16),
                label: const Text('Export CSV'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF004D40),
                  side: const BorderSide(color: Color(0xFF004D40), width: 1.2),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // Adaptive Encounter Cards View for Mobile & Tablet (< 1050px)
  Widget _buildAdaptiveEncounterCards(List<ClinicalEncounter> encounters) {
    if (encounters.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        alignment: Alignment.center,
        child: const Column(
          children: [
            Icon(Icons.search_off_rounded, size: 40, color: Color(0xFF94A3B8)),
            SizedBox(height: 12),
            Text(
              'No clinical encounters match the filter criteria.',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Color(0xFF64748B),
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: encounters.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final encounter = encounters[index];
        return _buildAdaptiveEncounterCard(encounter);
      },
    );
  }

  Widget _buildAdaptiveEncounterCard(ClinicalEncounter encounter) {
    final isHighRisk = encounter.riskLevel.toLowerCase().contains('high');
    final isModerate = encounter.riskLevel.toLowerCase().contains('mod');

    final riskBadgeColor = isHighRisk
        ? const Color(0xFFDC2626)
        : isModerate
            ? const Color(0xFFD97706)
            : const Color(0xFF059669);

    final riskBadgeBg = isHighRisk
        ? const Color(0xFFFEE2E2)
        : isModerate
            ? const Color(0xFFFEF3C7)
            : const Color(0xFFD1FAE5);

    final riskIcon = isHighRisk
        ? Icons.error_outline_rounded
        : isModerate
            ? Icons.warning_amber_rounded
            : Icons.check_circle_outline_rounded;

    final isReviewed = encounter.status.toLowerCase() == 'reviewed';
    final formattedDate =
        DateFormat('MMM dd, yyyy • hh:mm a').format(encounter.createdAt);

    final hr = encounter.vitals?['heartRate'] ??
        encounter.vitals?['pulse'] ??
        encounter.rawData['vitals']?['heartRate'];
    final spo2 = encounter.vitals?['spo2'] ??
        encounter.rawData['vitals']?['spo2'];
    final temp = encounter.vitals?['temperature'] ??
        encounter.rawData['vitals']?['temperature'];

    return InkWell(
      onTap: () => _showEncounterDetailsModal(encounter),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Condition Name + Risk Level Badge
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    encounter.friendlyName.isNotEmpty
                        ? encounter.friendlyName
                        : encounter.conditionName,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0F172A),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: riskBadgeBg,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(riskIcon, size: 12, color: riskBadgeColor),
                      const SizedBox(width: 4),
                      Text(
                        encounter.riskLevel.toUpperCase(),
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: riskBadgeColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Patient Metadata Row
            Row(
              children: [
                const Icon(Icons.person_outline_rounded,
                    size: 14, color: Color(0xFF64748B)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${encounter.patientName} • ${encounter.patientAge} yrs • ${encounter.patientGender}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF334155),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // Date & Encounter ID Row
            Row(
              children: [
                const Icon(Icons.calendar_today_outlined,
                    size: 12, color: Color(0xFF94A3B8)),
                const SizedBox(width: 4),
                Text(
                  formattedDate,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
                const SizedBox(width: 8),
                Text(
                  '#${encounter.id}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF94A3B8),
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
            // IoT Vitals Strip (if available)
            if (hr != null || spo2 != null || temp != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (hr != null)
                    _buildCompactVitalPill(
                      Icons.favorite_rounded,
                      '$hr BPM',
                      const Color(0xFFE11D48),
                    ),
                  if (spo2 != null)
                    _buildCompactVitalPill(
                      Icons.air_rounded,
                      '$spo2% SpO₂',
                      const Color(0xFF2563EB),
                    ),
                  if (temp != null)
                    _buildCompactVitalPill(
                      Icons.thermostat_rounded,
                      '$temp°C',
                      const Color(0xFFD97706),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            // Confidence Progress Bar
            Row(
              children: [
                Text(
                  '${(encounter.confidence * 100).toStringAsFixed(1)}% Confidence',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isHighRisk
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF00796B),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: encounter.confidence.clamp(0.0, 1.0),
                      minHeight: 5,
                      backgroundColor: const Color(0xFFF1F5F9),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isHighRisk
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF00796B),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Footer: Status Pill + View Details Action
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isReviewed
                        ? const Color(0xFFECFDF5)
                        : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isReviewed
                          ? const Color(0xFFA7F3D0)
                          : const Color(0xFFFDE68A),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isReviewed
                            ? Icons.check_circle_rounded
                            : Icons.schedule_rounded,
                        size: 12,
                        color: isReviewed
                            ? const Color(0xFF059669)
                            : const Color(0xFFD97706),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isReviewed ? 'Reviewed' : 'Pending Review',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isReviewed
                              ? const Color(0xFF065F46)
                              : const Color(0xFF92400E),
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showEncounterDetailsModal(encounter),
                  icon: const Icon(Icons.visibility_outlined, size: 14),
                  label: const Text('View Details'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF004D40),
                    side:
                        const BorderSide(color: Color(0xFF004D40), width: 1.0),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactVitalPill(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChoiceChip(
    String label,
    String currentVal,
    ValueChanged<String> onSelected, {
    Color? color,
  }) {
    final isSelected = currentVal == label;
    final activeColor = color ?? const Color(0xFF004D40);

    return InkWell(
      onTap: () => onSelected(label),
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? activeColor : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? activeColor : const Color(0xFFE2E8F0),
          ),
        ),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 200),
          style: TextStyle(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : const Color(0xFF475569),
            fontFamily: 'Inter',
          ),
          child: Text(label),
        ),
      ),
    );
  }

  // Real-Time Clinical Data Table with Smooth Animations
  Widget _buildClinicalDataTable(List<ClinicalEncounter> encounters) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Minimum table width to avoid column cramping on narrower screens
          const minTableWidth = 1140.0;
          final tableWidth = constraints.maxWidth < minTableWidth
              ? minTableWidth
              : constraints.maxWidth;

          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              child: Column(
                children: [
                  // Table Header Row
                  Container(
                    color: const Color(0xFFF8FAFC),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                    child: const Row(
                      children: [
                        SizedBox(
                          width: 150,
                          child: Text(
                            'Date / Time',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 160,
                          child: Text(
                            'Patient Details',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            'Condition Name & Confidence %',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: Text(
                            'Risk Level',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'Patient Vitals (BPM, SpO₂, Temp)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 130,
                          child: Text(
                            'Review Status',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              'Action',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: Color(0xFFE2E8F0)),
                  // Animated Table Body Rows
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: ListView.separated(
                      key: ValueKey('table_${encounters.length}_${_riskFilter}_$_statusFilter'),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: encounters.length,
                      separatorBuilder: (context, index) =>
                          const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      itemBuilder: (context, index) {
                        final encounter = encounters[index];
                        return _InteractiveTableRow(
                          key: ValueKey(encounter.id),
                          encounter: encounter,
                          onTap: () => _showEncounterDetailsModal(encounter),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // Clinical Case Inspection Modal with Smooth Entrance & Animations
  void _showEncounterDetailsModal(ClinicalEncounter encounter) {
    final notesController =
        TextEditingController(text: encounter.clinicianNotes);
    String selectedRiskLevel =
        ['Low', 'Moderate', 'High', 'Critical'].firstWhere(
      (r) => r.toLowerCase() == encounter.riskLevel.toLowerCase(),
      orElse: () => 'Moderate',
    );
    bool isSaving = false;

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Encounter Inspection',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 250),
      transitionBuilder: (context, anim, secondaryAnim, child) {
        final curvedValue = Curves.easeOutQuart.transform(anim.value);
        return Transform.scale(
          scale: 0.95 + (0.05 * curvedValue),
          child: Opacity(
            opacity: anim.value,
            child: child,
          ),
        );
      },
      pageBuilder: (dialogCtx, anim, secondaryAnim) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final isHighRisk =
                selectedRiskLevel.toLowerCase().contains('high') ||
                selectedRiskLevel.toLowerCase().contains('crit');
            final isModerate =
                selectedRiskLevel.toLowerCase().contains('mod');

            final riskBadgeColor = isHighRisk
                ? const Color(0xFFDC2626)
                : isModerate
                    ? const Color(0xFFD97706)
                    : const Color(0xFF059669);

            final riskBadgeBg = isHighRisk
                ? const Color(0xFFFEE2E2)
                : isModerate
                    ? const Color(0xFFFEF3C7)
                    : const Color(0xFFD1FAE5);

            final isMobileModal = MediaQuery.of(context).size.width < 650;

            return Dialog(
              insetPadding: EdgeInsets.symmetric(
                horizontal: isMobileModal ? 12 : 32,
                vertical: isMobileModal ? 14 : 24,
              ),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: isMobileModal ? double.infinity : 760,
                  maxHeight: MediaQuery.of(context).size.height * 0.90,
                ),
                padding: EdgeInsets.all(isMobileModal ? 16 : 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Modal Header
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE0F2F1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.assignment_ind_rounded,
                            color: Color(0xFF004D40),
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Clinical Encounter Inspection: #${encounter.id}',
                                style: TextStyle(
                                  fontSize: isMobileModal ? 15 : 18,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF0F172A),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                'Captured on ${DateFormat('MMMM dd, yyyy • hh:mm:ss a').format(encounter.createdAt)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(dialogCtx).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Divider(height: 1, color: Color(0xFFE2E8F0)),
                    const SizedBox(height: 16),
                    // Modal Body
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Patient Demographics Card
                            Container(
                              margin: const EdgeInsets.only(bottom: 16),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: const Color(0xFFCBD5E1)),
                              ),
                              child: isMobileModal
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding: const EdgeInsets.all(6),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF004D40),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: const Icon(
                                                Icons.person_rounded,
                                                color: Colors.white,
                                                size: 16,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text(
                                                    'PATIENT NAME',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Color(0xFF64748B),
                                                      letterSpacing: 0.3,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 1),
                                                  Text(
                                                    encounter.patientName,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Color(0xFF0F172A),
                                                    ),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text(
                                                    'AGE',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Color(0xFF64748B),
                                                      letterSpacing: 0.3,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 1),
                                                  Text(
                                                    '${encounter.patientAge} years',
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Color(0xFF1E293B),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text(
                                                    'GENDER',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Color(0xFF64748B),
                                                      letterSpacing: 0.3,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 1),
                                                  Text(
                                                    encounter.patientGender,
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Color(0xFF1E293B),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    )
                                  : Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF004D40),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: const Icon(
                                            Icons.person_rounded,
                                            color: Colors.white,
                                            size: 20,
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Row(
                                            children: [
                                              Expanded(
                                                flex: 2,
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    const Text(
                                                      'PATIENT NAME',
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color:
                                                            Color(0xFF64748B),
                                                        letterSpacing: 0.3,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      encounter.patientName,
                                                      style: const TextStyle(
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color:
                                                            Color(0xFF0F172A),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    const Text(
                                                      'AGE',
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color:
                                                            Color(0xFF64748B),
                                                        letterSpacing: 0.3,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      '${encounter.patientAge} years',
                                                      style: const TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color:
                                                            Color(0xFF1E293B),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    const Text(
                                                      'GENDER',
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color:
                                                            Color(0xFF64748B),
                                                        letterSpacing: 0.3,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      encounter.patientGender,
                                                      style: const TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color:
                                                            Color(0xFF1E293B),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                        // 1. Primary AI Assessment Card
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.biotech_rounded,
                                    color: Color(0xFF004D40),
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  const Text(
                                    'Primary AI Assessment',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  const Spacer(),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: riskBadgeBg,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'Risk: ${encounter.riskLevel}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: riskBadgeColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Text(
                                encounter.friendlyName,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Scientific Classification: ${encounter.conditionName}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              const SizedBox(height: 12),
                              // Confidence bar
                              Row(
                                children: [
                                  const Text(
                                    'Model Confidence: ',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                  Text(
                                    '${(encounter.confidence * 100).toStringAsFixed(1)}%',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: isHighRisk
                                          ? const Color(0xFFDC2626)
                                          : const Color(0xFF004D40),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                    begin: 0.0,
                                    end: encounter.confidence.clamp(0.0, 1.0),
                                  ),
                                  duration: const Duration(milliseconds: 700),
                                  curve: Curves.easeOutCubic,
                                  builder: (context, animProgress, _) =>
                                      LinearProgressIndicator(
                                    value: animProgress,
                                    minHeight: 8,
                                    backgroundColor: const Color(0xFFE2E8F0),
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      riskBadgeColor,
                                    ),
                                  ),
                                ),
                              ),
                              if (encounter.diagnosticSynthesis.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                const Text(
                                  'Diagnostic Synthesis',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  encounter.diagnosticSynthesis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF334155),
                                    height: 1.45,
                                  ),
                                ),
                              ],
                              if (encounter.anatomicalLocation != null &&
                                  encounter.anatomicalLocation!.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.location_on_outlined,
                                      size: 15,
                                      color: Color(0xFF00796B),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Anatomical Site: ${encounter.anatomicalLocation}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF00796B),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 2. Differential Diagnoses Section
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.insights_rounded,
                                    size: 18,
                                    color: Color(0xFF00796B),
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'Differential Diagnoses',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              if (encounter.differentialDiagnoses.isNotEmpty)
                                ...encounter.differentialDiagnoses.map((diff) {
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 10.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                diff.conditionName,
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFF1E293B),
                                                ),
                                              ),
                                            ),
                                            Text(
                                              diff.formattedProbability,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: Color(0xFF475569),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: LinearProgressIndicator(
                                            value: diff.probability.clamp(0.0, 1.0),
                                            minHeight: 5,
                                            backgroundColor:
                                                const Color(0xFFF1F5F9),
                                            valueColor:
                                                const AlwaysStoppedAnimation<Color>(
                                              Color(0xFF00796B),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                })
                              else
                                const Text(
                                  'Primary definitive classification. No secondary differential markers identified.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 3. Patient Symptoms & Active Medications
                        isMobileModal
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: const Color(0xFFE2E8F0),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Row(
                                          children: [
                                            Icon(
                                              Icons.notes_rounded,
                                              size: 16,
                                              color: Color(0xFF00796B),
                                            ),
                                            SizedBox(width: 6),
                                            Text(
                                              'Patient Reported Symptoms',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          encounter.symptoms,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: const Color(0xFFE2E8F0),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Row(
                                          children: [
                                            Icon(
                                              Icons.medication_outlined,
                                              size: 16,
                                              color: Color(0xFF00796B),
                                            ),
                                            SizedBox(width: 6),
                                            Text(
                                              'Active Medications',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          encounter.medication?.isNotEmpty ==
                                                  true
                                              ? encounter.medication!
                                              : 'None recorded',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: Color(0xFF475569),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius:
                                            BorderRadius.circular(10),
                                        border: Border.all(
                                          color: const Color(0xFFE2E8F0),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Row(
                                            children: [
                                              Icon(
                                                Icons.notes_rounded,
                                                size: 16,
                                                color: Color(0xFF00796B),
                                              ),
                                              SizedBox(width: 6),
                                              Text(
                                                'Patient Reported Symptoms',
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            encounter.symptoms,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: Color(0xFF475569),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius:
                                            BorderRadius.circular(10),
                                        border: Border.all(
                                          color: const Color(0xFFE2E8F0),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Row(
                                            children: [
                                              Icon(
                                                Icons.medication_outlined,
                                                size: 16,
                                                color: Color(0xFF00796B),
                                              ),
                                              SizedBox(width: 6),
                                              Text(
                                                'Active Medications',
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            encounter.medication?.isNotEmpty ==
                                                    true
                                                ? encounter.medication!
                                                : 'None recorded',
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: Color(0xFF475569),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                        const SizedBox(height: 16),

                        // 4. Connected IoT Sensor Vitals
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFBFDBFE)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.monitor_heart_rounded,
                                    size: 18,
                                    color: Color(0xFF2563EB),
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'IoT Connected Hardware Vitals',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1E40AF),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              if (encounter.vitals != null &&
                                  encounter.vitals!.isNotEmpty)
                                Wrap(
                                  spacing: 16,
                                  runSpacing: 10,
                                  alignment: WrapAlignment.spaceAround,
                                  children: [
                                    _buildVitalItem(
                                      'Heart Rate',
                                      '${encounter.vitals!['heartRate'] ?? '—'} BPM',
                                      Icons.favorite,
                                      Colors.red,
                                    ),
                                    _buildVitalItem(
                                      'SpO₂',
                                      '${encounter.vitals!['spo2'] ?? '—'}%',
                                      Icons.water_drop,
                                      Colors.blue,
                                    ),
                                    if (encounter.vitals!['temperatureCelsius'] !=
                                        null)
                                      _buildVitalItem(
                                        'Body Temp',
                                        '${encounter.vitals!['temperatureCelsius']} °C',
                                        Icons.thermostat,
                                        Colors.orange,
                                      ),
                                    if (encounter.vitals!['perfusionIndex'] !=
                                        null)
                                      _buildVitalItem(
                                        'Perfusion Index',
                                        '${encounter.vitals!['perfusionIndex']}',
                                        Icons.speed,
                                        Colors.purple,
                                      ),
                                  ],
                                )
                              else
                                const Text(
                                  'No IoT telemetry stream captured during this encounter.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 5. Clinical Protocol Recommendations & Observations
                        if (encounter.protocolRecommendations.isNotEmpty) ...[
                          const Text(
                            'Clinical Protocol Recommendations',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...encounter.protocolRecommendations.map(
                            (rec) => Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(
                                    Icons.check_circle_outline,
                                    size: 16,
                                    color: Color(0xFF059669),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      rec,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                // Attending Clinician Review & Prescription Notes (Two-Way Sync)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFF86EFAC),
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      isMobileModal
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(
                                      Icons.rate_review_rounded,
                                      color: Color(0xFF16A34A),
                                      size: 18,
                                    ),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Attending Clinician Review',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF15803D),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    const Text(
                                      'Risk Level: ',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF166534),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Container(
                                        height: 32,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: const Color(0xFF86EFAC),
                                          ),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: DropdownButton<String>(
                                            isExpanded: true,
                                            value: selectedRiskLevel,
                                            items: const [
                                              DropdownMenuItem(
                                                value: 'Low',
                                                child: Text('Low Risk'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Moderate',
                                                child: Text('Moderate Risk'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'High',
                                                child: Text('High Risk'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Critical',
                                                child: Text('Critical Risk'),
                                              ),
                                            ],
                                            onChanged: (val) {
                                              if (val != null) {
                                                setDialogState(() =>
                                                    selectedRiskLevel = val);
                                              }
                                            },
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFF0F172A),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            )
                          : Row(
                              children: [
                                const Icon(
                                  Icons.rate_review_rounded,
                                  color: Color(0xFF16A34A),
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    'Attending Clinician Review & Prescription Remarks',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF15803D),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                // Confirm / Override Risk Level Dropdown
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'Risk Level: ',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF166534),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      height: 32,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius:
                                            BorderRadius.circular(6),
                                        border: Border.all(
                                          color: const Color(0xFF86EFAC),
                                        ),
                                      ),
                                      child: DropdownButtonHideUnderline(
                                        child: DropdownButton<String>(
                                          value: selectedRiskLevel,
                                          items: const [
                                            DropdownMenuItem(
                                              value: 'Low',
                                              child: Text('Low Risk'),
                                            ),
                                            DropdownMenuItem(
                                              value: 'Moderate',
                                              child: Text('Moderate Risk'),
                                            ),
                                            DropdownMenuItem(
                                              value: 'High',
                                              child: Text('High Risk'),
                                            ),
                                            DropdownMenuItem(
                                              value: 'Critical',
                                              child: Text('Critical Risk'),
                                            ),
                                          ],
                                          onChanged: (val) {
                                            if (val != null) {
                                              setDialogState(() =>
                                                  selectedRiskLevel = val);
                                            }
                                          },
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: notesController,
                        maxLines: 3,
                        decoration: InputDecoration(
                          hintText:
                              'Enter clinician prescription notes, follow-up instructions, or diagnostic remarks for mobile patient sync...',
                          hintStyle: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF94A3B8),
                          ),
                          contentPadding: const EdgeInsets.all(12),
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(
                              color: Color(0xFFBBF7D0),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(
                              color: Color(0xFFBBF7D0),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(
                              color: Color(0xFF16A34A),
                              width: 1.5,
                            ),
                          ),
                        ),
                        style: const TextStyle(fontSize: 13, height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                const SizedBox(height: 14),
                // Modal Footer
                isMobileModal
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ElevatedButton.icon(
                            onPressed: isSaving
                                ? null
                                : () async {
                                    final messenger =
                                        ScaffoldMessenger.of(context);
                                    setDialogState(() => isSaving = true);
                                    final doctor = FirebaseAuth
                                            .instance.currentUser?.email ??
                                        'Attending Clinician';
                                    final notes = notesController.text.trim();
                                    final updatedData = <String, dynamic>{
                                      'status': 'Reviewed',
                                      'clinicianNotes': notes,
                                      'riskLevel': selectedRiskLevel,
                                      'reviewedBy': doctor,
                                      'reviewedAt':
                                          DateTime.now().toIso8601String(),
                                    };

                                    try {
                                      await _firestore
                                          .collection('skin_triage_reports')
                                          .doc(encounter.id)
                                          .update(updatedData);

                                      try {
                                        await _firestore
                                            .collection('clinical_encounters')
                                            .doc(encounter.id)
                                            .update(updatedData);
                                      } catch (_) {}

                                      if (dialogCtx.mounted) {
                                        Navigator.of(dialogCtx).pop();
                                      }
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Case #${encounter.id} marked as Reviewed by $doctor!',
                                          ),
                                          backgroundColor:
                                              const Color(0xFF004D40),
                                        ),
                                      );
                                    } catch (e) {
                                      if (dialogCtx.mounted) {
                                        setDialogState(() => isSaving = false);
                                        messenger.showSnackBar(
                                          SnackBar(
                                            content:
                                                Text('Failed to save case: $e'),
                                            backgroundColor:
                                                Colors.red.shade800,
                                          ),
                                        );
                                      }
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF004D40),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                            ),
                            icon: isSaving
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.verified_rounded, size: 16),
                            label: const Text('Save & Mark as Reviewed'),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () async {
                                    final messenger =
                                        ScaffoldMessenger.of(context);
                                    messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Downloading MediScanAI_Report_${encounter.id}.pdf...',
                                        ),
                                        backgroundColor:
                                            const Color(0xFF004D40),
                                        duration: const Duration(seconds: 2),
                                      ),
                                    );
                                    await PdfReportDownloader
                                        .downloadEncounterPdf(
                                      encounter: encounter,
                                      overrideRiskLevel: selectedRiskLevel,
                                      clinicianNotes:
                                          notesController.text.trim(),
                                      reviewedBy: FirebaseAuth.instance
                                              .currentUser?.email ??
                                          'Attending Clinician',
                                    );
                                  },
                                  icon: const Icon(Icons.download_rounded,
                                      size: 15),
                                  label: const Text('Download PDF'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF004D40),
                                    side: const BorderSide(
                                      color: Color(0xFF004D40),
                                      width: 1.2,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 10,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () =>
                                      Navigator.of(dialogCtx).pop(),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: const Text(
                                    'Close',
                                    style: TextStyle(color: Color(0xFF64748B)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          // Instant Vector PDF Report Download
                          OutlinedButton.icon(
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Downloading MediScanAI_Report_${encounter.id}.pdf...',
                                  ),
                                  backgroundColor: const Color(0xFF004D40),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                              await PdfReportDownloader.downloadEncounterPdf(
                                encounter: encounter,
                                overrideRiskLevel: selectedRiskLevel,
                                clinicianNotes: notesController.text.trim(),
                                reviewedBy: FirebaseAuth
                                        .instance.currentUser?.email ??
                                    'Attending Clinician',
                              );
                            },
                            icon: const Icon(Icons.download_rounded, size: 16),
                            label: const Text('Download PDF'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF004D40),
                              side: const BorderSide(
                                color: Color(0xFF004D40),
                                width: 1.2,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                            child: const Text(
                              'Close',
                              style: TextStyle(color: Color(0xFF64748B)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton.icon(
                            onPressed: isSaving
                                ? null
                                : () async {
                                    final messenger =
                                        ScaffoldMessenger.of(context);
                                    setDialogState(() => isSaving = true);
                                    final doctor = FirebaseAuth
                                            .instance.currentUser?.email ??
                                        'Attending Clinician';
                                    final notes = notesController.text.trim();
                                    final updatedData = <String, dynamic>{
                                      'status': 'Reviewed',
                                      'clinicianNotes': notes,
                                      'riskLevel': selectedRiskLevel,
                                      'reviewedBy': doctor,
                                      'reviewedAt':
                                          DateTime.now().toIso8601String(),
                                    };

                                    try {
                                      await _firestore
                                          .collection('skin_triage_reports')
                                          .doc(encounter.id)
                                          .update(updatedData);

                                      try {
                                        await _firestore
                                            .collection('clinical_encounters')
                                            .doc(encounter.id)
                                            .update(updatedData);
                                      } catch (_) {}

                                      if (dialogCtx.mounted) {
                                        Navigator.of(dialogCtx).pop();
                                      }
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Case #${encounter.id} marked as Reviewed by $doctor!',
                                          ),
                                          backgroundColor:
                                              const Color(0xFF004D40),
                                        ),
                                      );
                                    } catch (e) {
                                      if (dialogCtx.mounted) {
                                        setDialogState(() => isSaving = false);
                                        messenger.showSnackBar(
                                          SnackBar(
                                            content:
                                                Text('Failed to save case: $e'),
                                            backgroundColor:
                                                Colors.red.shade800,
                                          ),
                                        );
                                      }
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF004D40),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                            ),
                            icon: isSaving
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.verified_rounded, size: 16),
                            label: const Text('Save & Mark as Reviewed'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildVitalItem(
    String label,
    String value,
    IconData icon,
    Color color,
  ) {
    return Row(
      children: [
        Icon(icon, color: color, size: 16),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0F172A),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Clean empty state (no simulation/demo inject buttons)
  Widget _buildEmptyState(bool noDataAtAll) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: const BoxDecoration(
                color: Color(0xFFE0F2F1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.medical_services_outlined,
                size: 44,
                color: Color(0xFF004D40),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              noDataAtAll
                  ? 'Awaiting Clinical Encounters'
                  : 'No Encounters Match Filter',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              noDataAtAll
                  ? 'Live synchronization is active. Incoming triage reports from mobile scans will appear here in real-time.'
                  : 'Try resetting the search query or adjusting risk and review status filters.',
              style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive KPI summary card featuring smooth metric counting and subtle hover elevation.
class _InteractiveStatCard extends StatefulWidget {
  final String title;
  final int value;
  final String subtitle;
  final IconData icon;
  final Color iconColor;
  final Color bgColor;
  final double width;
  final bool isCompact;

  const _InteractiveStatCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.iconColor,
    required this.bgColor,
    required this.width,
    this.isCompact = false,
  });

  @override
  State<_InteractiveStatCard> createState() => _InteractiveStatCardState();
}

class _InteractiveStatCardState extends State<_InteractiveStatCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isCompact = widget.isCompact;
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _isHovered ? -3 : 0, 0),
        width: widget.width,
        padding: EdgeInsets.all(isCompact ? 12 : 18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _isHovered
                ? widget.iconColor.withValues(alpha: 0.5)
                : const Color(0xFFE2E8F0),
            width: _isHovered ? 1.5 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: _isHovered
                  ? widget.iconColor.withValues(alpha: 0.12)
                  : Colors.black.withValues(alpha: 0.03),
              blurRadius: _isHovered ? 14 : 4,
              offset: Offset(0, _isHovered ? 6 : 2),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: EdgeInsets.all(isCompact ? 9 : 12),
              decoration: BoxDecoration(
                color: widget.bgColor,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(widget.icon,
                  color: widget.iconColor, size: isCompact ? 18 : 22),
            ),
            SizedBox(width: isCompact ? 10 : 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isCompact ? 12 : 13,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 3),
                  TweenAnimationBuilder<int>(
                    tween: IntTween(begin: 0, end: widget.value),
                    duration: const Duration(milliseconds: 650),
                    curve: Curves.easeOutCubic,
                    builder: (context, countVal, _) {
                      return Text(
                        '$countVal',
                        style: TextStyle(
                          fontSize: isCompact ? 22 : 26,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                          letterSpacing: -0.5,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isCompact ? 10 : 11,
                      color: const Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive clinical table row featuring subtle hover highlighting and an animated confidence bar.
class _InteractiveTableRow extends StatefulWidget {
  final ClinicalEncounter encounter;
  final VoidCallback onTap;

  const _InteractiveTableRow({
    super.key,
    required this.encounter,
    required this.onTap,
  });

  @override
  State<_InteractiveTableRow> createState() => _InteractiveTableRowState();
}

class _InteractiveTableRowState extends State<_InteractiveTableRow> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final encounter = widget.encounter;
    final isHighRisk = encounter.riskLevel.toLowerCase().contains('high');
    final isModerate = encounter.riskLevel.toLowerCase().contains('mod');

    final riskBadgeColor = isHighRisk
        ? const Color(0xFFDC2626)
        : isModerate
            ? const Color(0xFFD97706)
            : const Color(0xFF059669);

    final riskBadgeBg = isHighRisk
        ? const Color(0xFFFEE2E2)
        : isModerate
            ? const Color(0xFFFEF3C7)
            : const Color(0xFFD1FAE5);

    final riskIcon = isHighRisk
        ? Icons.error_outline_rounded
        : isModerate
            ? Icons.warning_amber_rounded
            : Icons.check_circle_outline_rounded;

    final formattedDate =
        DateFormat('MMM dd, yyyy • hh:mm a').format(encounter.createdAt);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: InkWell(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          color: _isHovered ? const Color(0xFFF8FAFC) : Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              // 1. Date / Time
              SizedBox(
                width: 150,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      formattedDate,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '#${encounter.id}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF94A3B8),
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              // 2. Patient Demographics
              SizedBox(
                width: 160,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      encounter.patientName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${encounter.patientAge} yrs • ${encounter.patientGender}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              // 3. Condition Name & Animated Confidence Bar
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.only(right: 16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        encounter.friendlyName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Text(
                            '${(encounter.confidence * 100).toStringAsFixed(1)}% Confidence',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isHighRisk
                                  ? const Color(0xFFDC2626)
                                  : const Color(0xFF00796B),
                            ),
                          ),
                          if (encounter.anatomicalLocation != null &&
                              encounter.anatomicalLocation!.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              '•  ${encounter.anatomicalLocation}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: SizedBox(
                          width: 130,
                          height: 4,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              begin: 0.0,
                              end: encounter.confidence.clamp(0.0, 1.0),
                            ),
                            duration: const Duration(milliseconds: 600),
                            curve: Curves.easeOutCubic,
                            builder: (context, progressVal, _) =>
                                LinearProgressIndicator(
                              value: progressVal,
                              backgroundColor: const Color(0xFFE2E8F0),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                isHighRisk
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFF00796B),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // 4. Risk Level Badge
              SizedBox(
                width: 140,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: riskBadgeBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(riskIcon, color: riskBadgeColor, size: 14),
                          const SizedBox(width: 5),
                          Text(
                            encounter.riskLevel.toUpperCase(),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: riskBadgeColor,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // 5. Patient Vitals (BPM, SpO₂, Temp)
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12.0),
                  child: encounter.hasVitals
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFBFDBFE)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.favorite_rounded,
                                size: 13,
                                color: Color(0xFF2563EB),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  encounter.formattedVitals,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF1E40AF),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : const Text(
                          '—',
                          style: TextStyle(
                            fontSize: 14,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                ),
              ),
              // 6. Review Status
              SizedBox(
                width: 130,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: encounter.status == 'Reviewed'
                            ? const Color(0xFFD1FAE5)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            encounter.status == 'Reviewed'
                                ? Icons.check_circle_rounded
                                : Icons.schedule_rounded,
                            size: 12,
                            color: encounter.status == 'Reviewed'
                                ? const Color(0xFF065F46)
                                : const Color(0xFF64748B),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            encounter.status,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: encounter.status == 'Reviewed'
                                  ? const Color(0xFF065F46)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // 7. Action Button
              SizedBox(
                width: 120,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: widget.onTap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF004D40),
                      side: const BorderSide(color: Color(0xFF004D40)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    icon: const Icon(Icons.visibility_outlined, size: 14),
                    label: const Text(
                      'View Details',
                      style:
                          TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
