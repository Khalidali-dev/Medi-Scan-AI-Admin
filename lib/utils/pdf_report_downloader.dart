import 'dart:js_interop';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:web/web.dart' as web;

import '../models/clinical_encounter.dart';

/// Medical-grade PDF report generator and direct browser downloader for MediScanAI.
class PdfReportDownloader {
  PdfReportDownloader._();

  /// Generates an A4 vector clinical triage report and triggers an immediate
  /// browser file download without opening the native print dialog.
  static Future<void> downloadEncounterPdf({
    required ClinicalEncounter encounter,
    String? overrideRiskLevel,
    String? clinicianNotes,
    String? reviewedBy,
  }) async {
    final effectiveRisk = overrideRiskLevel ?? encounter.riskLevel;
    final effectiveNotes = clinicianNotes ?? encounter.clinicianNotes;
    final effectiveDoctor = reviewedBy ??
        (encounter.reviewedBy.isNotEmpty
            ? encounter.reviewedBy
            : 'Attending Clinician');

    final doc = pw.Document();

    final dateFormatted =
        DateFormat("MMMM dd, yyyy 'at' hh:mm a").format(encounter.createdAt);
    final printDate =
        DateFormat("MMMM dd, yyyy 'at' hh:mm a").format(DateTime.now());

    // Format Age / Gender cleanly and guard against missing numbers
    final rawAge = encounter.patientAge.trim();
    final ageNum = num.tryParse(rawAge);
    final hasValidAge = rawAge.isNotEmpty &&
        rawAge != '0' &&
        rawAge.toUpperCase() != 'N/A' &&
        (ageNum == null || ageNum > 0);

    final rawGender = encounter.patientGender.trim();
    final hasValidGender = rawGender.isNotEmpty &&
        rawGender.toUpperCase() != 'N/A' &&
        rawGender.toLowerCase() != 'unknown' &&
        rawGender.toLowerCase() != 'unspecified';

    final String ageGenderDisplay;
    if (hasValidAge && hasValidGender) {
      ageGenderDisplay = '$rawAge yrs / $rawGender';
    } else if (hasValidAge) {
      ageGenderDisplay = '$rawAge yrs';
    } else if (hasValidGender) {
      ageGenderDisplay = rawGender;
    } else {
      ageGenderDisplay = 'Not specified';
    }

    // Parse and guard biometric vitals (display "Not measured" if null or <= 0)
    final rawHr = _parseVital(encounter.vitals?['heartRate'] ??
        encounter.vitals?['pulse'] ??
        encounter.rawData['vitals']?['heartRate']);
    final hrDisplay = (rawHr != null && rawHr > 0)
        ? '${rawHr.toInt()} BPM'
        : 'Not measured';

    final rawSpo2 = _parseVital(encounter.vitals?['spo2'] ??
        encounter.rawData['vitals']?['spo2']);
    final spo2Display = (rawSpo2 != null && rawSpo2 > 0)
        ? '${rawSpo2.toInt()}%'
        : 'Not measured';

    final rawTemp = _parseVital(encounter.vitals?['temperatureCelsius'] ??
        encounter.vitals?['temperature'] ??
        encounter.rawData['vitals']?['temperature']);
    final tempDisplay = (rawTemp != null && rawTemp > 0)
        ? '${rawTemp.toDouble().toStringAsFixed(1)} C'
        : 'Not measured';

    final isHighRisk = effectiveRisk.toLowerCase().contains('high') ||
        effectiveRisk.toLowerCase().contains('critical');
    final isModerate = effectiveRisk.toLowerCase().contains('mod');

    final riskColor = isHighRisk
        ? PdfColors.red700
        : isModerate
            ? PdfColors.amber800
            : PdfColors.teal700;

    final riskBgColor = isHighRisk
        ? PdfColors.red50
        : isModerate
            ? PdfColors.amber50
            : PdfColors.teal50;

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 32, vertical: 28),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // 1. Hospital & Portal Header
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'MediScanAI Clinical Triage Report',
                        style: pw.TextStyle(
                          fontSize: 18,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.teal900,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'MediScanAI Neural Edge-AI Diagnostic Center | Department of Clinical Dermatology',
                        style: const pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.grey700,
                        ),
                      ),
                      pw.Text(
                        'Tertiary Patient Triage, Telemetry Synchronization & Care Registry',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey600,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: pw.BoxDecoration(
                          color: riskBgColor,
                          borderRadius: pw.BorderRadius.circular(6),
                          border: pw.Border.all(color: riskColor, width: 1),
                        ),
                        child: pw.Text(
                          '${effectiveRisk.toUpperCase()} RISK',
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                            color: riskColor,
                          ),
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'Encounter: #${encounter.id}',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.grey800,
                        ),
                      ),
                      pw.Text(
                        'Generated: $printDate',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 10),
              pw.Divider(thickness: 1.5, color: PdfColors.teal800),
              pw.SizedBox(height: 10),

              // 2. Patient Demographics Block
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey100,
                  borderRadius: pw.BorderRadius.circular(6),
                  border: pw.Border.all(color: PdfColors.grey300),
                ),
                child: pw.Row(
                  children: [
                    pw.Expanded(
                      flex: 3,
                      child: _buildMetaItem('PATIENT NAME', encounter.patientName),
                    ),
                    pw.Expanded(
                      flex: 2,
                      child: _buildMetaItem('AGE / GENDER', ageGenderDisplay),
                    ),
                    pw.Expanded(
                      flex: 3,
                      child: _buildMetaItem('TRIAGE DATE & TIME', dateFormatted),
                    ),
                    pw.Expanded(
                      flex: 2,
                      child: _buildMetaItem(
                        'ANATOMICAL SITE',
                        encounter.anatomicalLocation ?? 'Unspecified',
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 12),

              // 3. IoT Biometric Telemetry (Vitals)
              pw.Text(
                '1. PHYSIOLOGICAL TELEMETRY (IOT BIOMETRICS)',
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.teal900,
                ),
              ),
              pw.SizedBox(height: 5),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey50,
                  borderRadius: pw.BorderRadius.circular(6),
                  border: pw.Border.all(color: PdfColors.grey300),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
                  children: [
                    _buildVitalBox(
                      'HEART RATE / PULSE',
                      hrDisplay,
                    ),
                    _buildVitalBox(
                      'BLOOD OXYGEN (SpO2)',
                      spo2Display,
                    ),
                    _buildVitalBox(
                      'SKIN TEMPERATURE',
                      tempDisplay,
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 12),

              // 4. MediScanAI AI Assessment
              pw.Text(
                '2. MEDISCANAI NEURAL AI DERMATOLOGICAL ASSESSMENT',
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.teal900,
                ),
              ),
              pw.SizedBox(height: 5),
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.white,
                  borderRadius: pw.BorderRadius.circular(6),
                  border: pw.Border.all(color: PdfColors.grey300),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Expanded(
                          child: pw.Text(
                            encounter.conditionName,
                            style: pw.TextStyle(
                              fontSize: 13,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.grey900,
                            ),
                          ),
                        ),
                        pw.Text(
                          'Confidence: ${(encounter.confidence * 100).toStringAsFixed(1)}%',
                          style: pw.TextStyle(
                            fontSize: 11,
                            fontWeight: pw.FontWeight.bold,
                            color: riskColor,
                          ),
                        ),
                      ],
                    ),
                    if (encounter.friendlyName.isNotEmpty &&
                        encounter.friendlyName != encounter.conditionName) ...[
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'Patient Vernacular: ${encounter.friendlyName}',
                        style: const pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                    pw.SizedBox(height: 6),

                    // Top Differential Diagnoses
                    if (encounter.differentialDiagnoses.isNotEmpty) ...[
                      pw.Text(
                        'Differential Diagnoses (Top Candidate Spectrum):',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.grey700,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      ...encounter.differentialDiagnoses.take(3).map((diff) {
                        return pw.Padding(
                          padding: const pw.EdgeInsets.only(bottom: 2),
                          child: pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Expanded(
                                child: pw.Padding(
                                  padding: const pw.EdgeInsets.only(right: 12),
                                  child: pw.Text(
                                    '- ${diff.conditionName}',
                                    style: const pw.TextStyle(
                                      fontSize: 8.5,
                                      color: PdfColors.grey800,
                                    ),
                                  ),
                                ),
                              ),
                              pw.Text(
                                '${(diff.probability * 100).toStringAsFixed(1)}% (${diff.riskLevel} Risk)',
                                style: const pw.TextStyle(
                                  fontSize: 8.5,
                                  color: PdfColors.grey600,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      pw.SizedBox(height: 6),
                    ],

                    // Diagnostic Synthesis
                    if (encounter.diagnosticSynthesis.isNotEmpty) ...[
                      pw.Text(
                        'Diagnostic Synthesis:',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.grey700,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        encounter.diagnosticSynthesis,
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey800,
                          lineSpacing: 1.3,
                        ),
                      ),
                      pw.SizedBox(height: 6),
                    ],

                    // Symptoms & DRAP Medication
                    pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                'Reported Symptoms:',
                                style: pw.TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.grey700,
                                ),
                              ),
                              pw.Text(
                                encounter.symptoms.isNotEmpty
                                    ? encounter.symptoms
                                    : 'None recorded',
                                style: const pw.TextStyle(fontSize: 8.5),
                              ),
                            ],
                          ),
                        ),
                        pw.SizedBox(width: 12),
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                'DRAP Medication / Current Regimen:',
                                style: pw.TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: pw.FontWeight.bold,
                                  color: PdfColors.grey700,
                                ),
                              ),
                              pw.Text(
                                encounter.medication ?? 'None reported',
                                style: const pw.TextStyle(fontSize: 8.5),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 12),

              // 5. Physician Verification & Clinical Notes
              pw.Text(
                '3. ATTENDING PHYSICIAN VERIFICATION & PRESCRIPTION REMARKS',
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.teal900,
                ),
              ),
              pw.SizedBox(height: 5),
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.teal50,
                  borderRadius: pw.BorderRadius.circular(6),
                  border: pw.Border.all(color: PdfColors.teal200),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      children: [
                        pw.Text(
                          'Clinical Review Status: ',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          encounter.status == 'Reviewed'
                              ? 'Officially Reviewed & Verified'
                              : 'Pending Attending Physician Review',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: encounter.status == 'Reviewed'
                                ? PdfColors.teal800
                                : PdfColors.amber800,
                          ),
                        ),
                        pw.Spacer(),
                        pw.Text(
                          'Confirmed Risk: $effectiveRisk',
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                            color: riskColor,
                          ),
                        ),
                      ],
                    ),
                    pw.SizedBox(height: 5),
                    pw.Text(
                      'Clinician Notes / Prescription Remarks:',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.grey700,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      effectiveNotes.isNotEmpty
                          ? effectiveNotes
                          : 'No clinical notes recorded.',
                      style: const pw.TextStyle(
                        fontSize: 9,
                        lineSpacing: 1.3,
                        color: PdfColors.grey900,
                      ),
                    ),
                  ],
                ),
              ),

              pw.Spacer(),

              // 6. Signatures & Hospital Stamp
              pw.Divider(thickness: 1, color: PdfColors.grey400),
              pw.SizedBox(height: 8),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Reviewing Physician: $effectiveDoctor',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        'MediScanAI Triage Record | On-Device Neural Edge Classification',
                        style: const pw.TextStyle(
                          fontSize: 7.5,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      pw.Container(
                        width: 140,
                        decoration: const pw.BoxDecoration(
                          border: pw.Border(
                            bottom: pw.BorderSide(
                              color: PdfColors.grey600,
                              width: 1,
                            ),
                          ),
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Physician Signature & Stamp',
                        style: const pw.TextStyle(
                          fontSize: 7.5,
                          color: PdfColors.grey600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    // Save PDF to bytes and trigger browser file download via Blob anchor
    final bytes = await doc.save();
    final fileName = 'MediScanAI_Report_${encounter.id}.pdf';

    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'application/pdf'),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = fileName;
    anchor.click();
    web.URL.revokeObjectURL(url);
  }

  static pw.Widget _buildMetaItem(String label, String value) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(
            fontSize: 7,
            color: PdfColors.grey700,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ],
    );
  }

  static pw.Widget _buildVitalBox(String label, String value) {
    return pw.Column(
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(
            fontSize: 7.5,
            color: PdfColors.grey700,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: 10.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.teal900,
          ),
        ),
      ],
    );
  }

  static num? _parseVital(dynamic val) {
    if (val == null) return null;
    if (val is num) return val;
    if (val is String) {
      final cleaned = val.replaceAll(RegExp(r'[^0-9.]'), '');
      return num.tryParse(cleaned);
    }
    return null;
  }
}
