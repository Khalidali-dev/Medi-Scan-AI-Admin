import 'dart:convert';
import 'dart:js_interop';

import 'package:intl/intl.dart';
import 'package:web/web.dart' as web;

import '../models/clinical_encounter.dart';

/// Utilities for exporting clinical encounters to CSV format and triggering
/// browser download in Flutter Web.
class CsvExporter {
  CsvExporter._();

  /// Converts a list of [ClinicalEncounter] items to a clean CSV string.
  static String generateCsv(List<ClinicalEncounter> encounters) {
    final buffer = StringBuffer();

    // CSV Header row
    buffer.writeln(
      'Encounter ID,Date,Patient Name,Age,Gender,Primary Condition,Friendly Name,Confidence (%),Risk Level,Status,Heart Rate (BPM),SpO2 (%),Temperature (C),Symptoms,Medication,Clinician Notes,Reviewed By,Reviewed At',
    );

    final dateFormat = DateFormat('yyyy-MM-dd HH:mm:ss');

    for (final e in encounters) {
      final dateStr = dateFormat.format(e.createdAt);
      final hr = e.vitals?['heartRate']?.toString() ?? '—';
      final spo2 = e.vitals?['spo2']?.toString() ?? '—';
      final temp = e.vitals?['temperatureCelsius']?.toString() ?? '—';
      final reviewedAtStr = e.reviewedAt != null
          ? dateFormat.format(e.reviewedAt!)
          : '—';

      final row = [
        _escapeCsv(e.id),
        _escapeCsv(dateStr),
        _escapeCsv(e.patientName),
        _escapeCsv(e.patientAge),
        _escapeCsv(e.patientGender),
        _escapeCsv(e.conditionName),
        _escapeCsv(e.friendlyName),
        (e.confidence * 100).toStringAsFixed(1),
        _escapeCsv(e.riskLevel),
        _escapeCsv(e.status),
        _escapeCsv(hr),
        _escapeCsv(spo2),
        _escapeCsv(temp),
        _escapeCsv(e.symptoms),
        _escapeCsv(e.medication ?? 'None reported'),
        _escapeCsv(e.clinicianNotes),
        _escapeCsv(e.reviewedBy.isNotEmpty ? e.reviewedBy : 'Unassigned'),
        _escapeCsv(reviewedAtStr),
      ];

      buffer.writeln(row.join(','));
    }

    return buffer.toString();
  }

  /// Downloads CSV content as a file directly in the web browser.
  static void downloadCsv(
    String csvContent, {
    String fileName = 'mediscan_clinical_records.csv',
  }) {
    try {
      final bytes = utf8.encode(csvContent);
      final blob = web.Blob(
        [bytes.toJS].toJS,
        web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
      );
      final url = web.URL.createObjectURL(blob);
      final anchor = web.document.createElement('a') as web.HTMLAnchorElement
        ..href = url
        ..download = fileName;
      anchor.click();
      web.URL.revokeObjectURL(url);
    } catch (_) {}
  }

  static String _escapeCsv(String value) {
    var clean = value.replaceAll('\r\n', ' ').replaceAll('\n', ' ');
    if (clean.contains(',') || clean.contains('"')) {
      clean = '"${clean.replaceAll('"', '""')}"';
    }
    return clean;
  }
}

