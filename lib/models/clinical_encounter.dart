import 'package:cloud_firestore/cloud_firestore.dart';

/// Represents a differential diagnosis prediction.
class DifferentialDiagnosis {
  final String conditionName;
  final double probability;
  final String riskLevel;

  const DifferentialDiagnosis({
    required this.conditionName,
    required this.probability,
    required this.riskLevel,
  });

  String get formattedProbability => '${(probability * 100).toStringAsFixed(1)}%';
}

/// Clinical Encounter model for the MediScanAI Web Doctor Portal.
class ClinicalEncounter {
  final String id;
  final DateTime createdAt;
  final String conditionName;
  final String friendlyName;
  final double confidence;
  final String riskLevel;
  final String symptoms;
  final String? medication;
  final String diagnosticSynthesis;
  final List<String> clinicalObservations;
  final List<String> protocolRecommendations;
  final Map<String, dynamic>? vitals;
  final String status;
  final String? anatomicalLocation;
  final String? lesionTag;
  final List<DifferentialDiagnosis> differentialDiagnoses;
  final String patientName;
  final String patientAge;
  final String patientGender;
  final String clinicianNotes;
  final String reviewedBy;
  final DateTime? reviewedAt;
  final Map<String, dynamic> rawData;

  const ClinicalEncounter({
    required this.id,
    required this.createdAt,
    required this.conditionName,
    required this.friendlyName,
    required this.confidence,
    required this.riskLevel,
    required this.symptoms,
    this.medication,
    required this.diagnosticSynthesis,
    required this.clinicalObservations,
    required this.protocolRecommendations,
    this.vitals,
    this.status = 'Pending Review',
    this.anatomicalLocation,
    this.lesionTag,
    this.differentialDiagnoses = const [],
    this.patientName = 'Walk-in Patient',
    this.patientAge = '—',
    this.patientGender = '—',
    this.clinicianNotes = '',
    this.reviewedBy = '',
    this.reviewedAt,
    required this.rawData,
  });

  /// Formatted string representing key patient vitals.
  String get formattedVitals {
    if (vitals == null || vitals!.isEmpty) return '—';
    final hr = vitals!['heartRate'];
    final spo2 = vitals!['spo2'];
    final temp = vitals!['temperatureCelsius'];

    final parts = <String>[];
    if (hr != null && hr != 0) parts.add('$hr BPM');
    if (spo2 != null && spo2 != 0) parts.add('$spo2% SpO₂');
    if (temp != null && temp != 0) {
      final tempStr = (temp is num) ? temp.toStringAsFixed(1) : temp.toString();
      parts.add('$tempStr°C');
    }
    return parts.isNotEmpty ? parts.join(' • ') : '—';
  }

  bool get hasVitals {
    if (vitals == null || vitals!.isEmpty) return false;
    final hr = vitals!['heartRate'];
    final spo2 = vitals!['spo2'];
    return (hr != null && hr != 0) || (spo2 != null && spo2 != 0);
  }

  factory ClinicalEncounter.fromFirestore(String id, Map<String, dynamic> data) {
    // Parse createdAt or timestamp
    DateTime parsedDate = DateTime.now();
    if (data['timestamp'] != null) {
      final dynamic ts = data['timestamp'];
      if (ts is Timestamp) {
        parsedDate = ts.toDate();
      } else if (ts is String) {
        parsedDate = DateTime.tryParse(ts) ?? parsedDate;
      } else {
        try {
          parsedDate = (ts as dynamic).toDate();
        } catch (_) {}
      }
    } else if (data['createdAt'] != null) {
      if (data['createdAt'] is String) {
        parsedDate = DateTime.tryParse(data['createdAt'] as String) ?? DateTime.now();
      } else if (data['createdAt'] is Timestamp) {
        parsedDate = (data['createdAt'] as Timestamp).toDate();
      }
    } else if (data['syncedAt'] != null) {
      if (data['syncedAt'] is String) {
        parsedDate = DateTime.tryParse(data['syncedAt'] as String) ?? DateTime.now();
      }
    }

    // Extract condition name and friendly name
    String condName = data['conditionName'] as String? ?? '';
    String friendlyName = data['friendlyName'] as String? ?? '';
    double confidence = (data['confidence'] as num?)?.toDouble() ?? 0.0;
    String risk = data['riskLevel'] as String? ?? 'Moderate';

    // Fallback into nested skinAnalysis if present
    if (data['skinAnalysis'] is Map) {
      final sa = data['skinAnalysis'] as Map;
      if (condName.isEmpty) condName = sa['conditionName'] as String? ?? 'Skin Lesion';
      if (friendlyName.isEmpty) friendlyName = sa['friendlyNameEn'] as String? ?? condName;
      if (confidence == 0.0) confidence = (sa['confidence'] as num?)?.toDouble() ?? 0.0;
      if (risk.isEmpty || risk == 'Moderate') risk = sa['riskLevel'] as String? ?? risk;
    }

    if (condName.isEmpty) condName = 'Clinical Lesion';
    if (friendlyName.isEmpty) friendlyName = condName;

    // Diagnostic synthesis
    String synthesis = data['diagnosticSynthesis'] as String? ??
        data['diagnosticSynthesisEn'] as String? ??
        '';

    // Observations
    List<String> observations = [];
    if (data['clinicalObservations'] is List) {
      observations = (data['clinicalObservations'] as List)
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
    }

    // Protocol recommendations
    List<String> recs = [];
    if (data['protocolRecommendations'] is List) {
      recs = (data['protocolRecommendations'] as List)
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
    } else if (data['protocolRecommendationsEn'] is List) {
      recs = (data['protocolRecommendationsEn'] as List)
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
    }

    // Vitals
    Map<String, dynamic>? vitalsMap;
    if (data['vitals'] is Map) {
      vitalsMap = Map<String, dynamic>.from(data['vitals'] as Map);
    }

    // Differential Diagnoses
    final List<DifferentialDiagnosis> differentials = [];
    if (data['skinAnalysis'] is Map && data['skinAnalysis']['topPredictions'] is List) {
      for (final item in data['skinAnalysis']['topPredictions']) {
        if (item is Map) {
          final name = item['conditionName'] as String? ?? item['label'] as String? ?? '';
          if (name.isEmpty) continue;
          double prob = (item['confidencePercentage'] as num?)?.toDouble() ??
              (item['rawScore'] as num?)?.toDouble() ??
              0.0;
          if (prob > 1.0) prob = prob / 100.0;
          final diffRisk = item['riskLevel'] as String? ?? 'Low';
          differentials.add(DifferentialDiagnosis(
            conditionName: name,
            probability: prob,
            riskLevel: diffRisk,
          ));
        }
      }
    } else if (data['topPredictions'] is List) {
      for (final item in data['topPredictions']) {
        if (item is Map) {
          final name = item['conditionName'] as String? ?? item['label'] as String? ?? '';
          if (name.isEmpty) continue;
          double prob = (item['confidencePercentage'] as num?)?.toDouble() ??
              (item['rawScore'] as num?)?.toDouble() ??
              0.0;
          if (prob > 1.0) prob = prob / 100.0;
          final diffRisk = item['riskLevel'] as String? ?? 'Low';
          differentials.add(DifferentialDiagnosis(
            conditionName: name,
            probability: prob,
            riskLevel: diffRisk,
          ));
        }
      }
    }

    if (differentials.isEmpty) {
      Map<dynamic, dynamic>? rawProbs;
      if (data['skinAnalysis'] is Map && data['skinAnalysis']['rawProbabilities'] is Map) {
        rawProbs = data['skinAnalysis']['rawProbabilities'] as Map;
      } else if (data['rawProbabilities'] is Map) {
        rawProbs = data['rawProbabilities'] as Map;
      }
      if (rawProbs != null) {
        final entries = rawProbs.entries.toList();
        entries.sort((a, b) => ((b.value as num?)?.toDouble() ?? 0).compareTo((a.value as num?)?.toDouble() ?? 0));
        for (final e in entries.take(4)) {
          final name = e.key.toString();
          double prob = (e.value as num?)?.toDouble() ?? 0.0;
          if (prob > 1.0) prob = prob / 100.0;
          differentials.add(DifferentialDiagnosis(
            conditionName: name,
            probability: prob,
            riskLevel: prob >= 0.6 ? 'High' : (prob >= 0.3 ? 'Moderate' : 'Low'),
          ));
        }
      }
    }

    // Reviewed metadata
    DateTime? parsedReviewedAt;
    if (data['reviewedAt'] != null) {
      final dynamic rat = data['reviewedAt'];
      if (rat is Timestamp) {
        parsedReviewedAt = rat.toDate();
      } else if (rat is String) {
        parsedReviewedAt = DateTime.tryParse(rat);
      }
    }

    return ClinicalEncounter(
      id: id,
      createdAt: parsedDate,
      conditionName: condName,
      friendlyName: friendlyName,
      confidence: confidence,
      riskLevel: risk,
      symptoms: data['symptoms'] as String? ?? 'None reported',
      medication: data['medication'] as String?,
      diagnosticSynthesis: synthesis,
      clinicalObservations: observations,
      protocolRecommendations: recs,
      vitals: vitalsMap,
      status: data['status'] as String? ?? 'Pending Review',
      anatomicalLocation: data['anatomicalLocation'] as String?,
      lesionTag: data['lesionTag'] as String?,
      differentialDiagnoses: differentials,
      patientName: (data['patientName'] as String?)?.trim().isNotEmpty == true
          ? (data['patientName'] as String).trim()
          : 'Walk-in Patient',
      patientAge: (data['patientAge']?.toString().trim().isNotEmpty == true)
          ? data['patientAge'].toString().trim()
          : '—',
      patientGender: (data['patientGender'] as String?)?.trim().isNotEmpty == true
          ? (data['patientGender'] as String).trim()
          : '—',
      clinicianNotes: data['clinicianNotes'] as String? ?? '',
      reviewedBy: data['reviewedBy'] as String? ?? '',
      reviewedAt: parsedReviewedAt,
      rawData: data,
    );
  }
}
