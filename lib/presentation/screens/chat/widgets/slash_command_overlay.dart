import 'package:flutter/material.dart';
import '../../../../core/l10n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';

/// Describes an Adlos Work slash command with full 5-language localization
/// (`de`, `en`, `tr`, `sq`, `ar`) so typing `/` immediately displays commands
/// in the user's active app language while still matching cross-language aliases.
class WorkSlashCommand {
  final String id;
  final Map<String, String> triggers;
  final List<String> extraAliases;
  final Map<String, String> params;
  final Map<String, String> descriptions;
  final IconData icon;
  final Color color;
  final bool forGeneralRoom;
  final bool forProjectRoom;
  final bool appendSpace;

  const WorkSlashCommand({
    required this.id,
    required this.triggers,
    this.extraAliases = const [],
    required this.params,
    required this.descriptions,
    required this.icon,
    required this.color,
    this.forGeneralRoom = true,
    this.forProjectRoom = true,
    this.appendSpace = true,
  });

  String triggerFor(String lang) => triggers[lang] ?? triggers['en'] ?? triggers['de']!;

  String paramsFor(String lang) => params[lang] ?? params['en'] ?? params['de'] ?? '';

  String descriptionFor(String lang) => descriptions[lang] ?? descriptions['en'] ?? descriptions['de'] ?? '';

  bool matchesQuery(String rawQuery, String lang) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty || q == '/') return true;
    final clean = q.startsWith('/') ? q : '/$q';
    for (final t in triggers.values) {
      if (t.toLowerCase().startsWith(clean) || t.toLowerCase().contains(clean.substring(1))) {
        return true;
      }
    }
    for (final a in extraAliases) {
      if (a.toLowerCase().startsWith(clean) || a.toLowerCase().contains(clean.substring(1))) {
        return true;
      }
    }
    final desc = descriptionFor(lang).toLowerCase();
    return desc.contains(clean.substring(1));
  }
}

class WorkSlashCommandCatalog {
  static const List<WorkSlashCommand> all = [
    WorkSlashCommand(
      id: 'vacation',
      triggers: {
        'de': '/urlaub',
        'en': '/vacation',
        'tr': '/izin',
        'sq': '/pushim',
        'ar': '/إجازة',
        'fr': '/vacances',
        'es': '/vacaciones',
        'it': '/ferie',
        'pl': '/urlop',
        'cs': '/dovolena',
        'sk': '/dovolenka',
        'nl': '/vakantie',
        'pt': '/ferias',
        'ro': '/concediu',
        'hr': '/godisnji',
        'hu': '/szabadsag',
        'bg': '/отпуск',
        'uk': '/відпустка',
      },
      extraAliases: ['/leave', '/اجازة'],
      params: {
        'de': '<von> [bis]',
        'en': '<from> [to]',
        'tr': '<başlangıç> [bitiş]',
        'sq': '<nga> [deri]',
        'ar': '<من> [إلى]',
      },
      descriptions: {
        'de': 'Urlaub beantragen (z. B. 10.08.2026 14.08.2026)',
        'en': 'Request vacation (e.g. 10.08.2026 14.08.2026)',
        'tr': 'İzin talep et (örn. 10.08.2026 14.08.2026)',
        'sq': 'Kërko pushim (p.sh. 10.08.2026 14.08.2026)',
        'ar': 'طلب إجازة (مثال: 10.08.2026 14.08.2026)',
      },
      icon: Icons.beach_access_rounded,
      color: Color(0xFF0EA5E9),
    ),
    WorkSlashCommand(
      id: 'sick',
      triggers: {
        'de': '/krank',
        'en': '/sick',
        'tr': '/hastalik',
        'sq': '/semure',
        'ar': '/مرض',
        'fr': '/malade',
        'es': '/enfermo',
        'it': '/malato',
        'pl': '/chory',
        'cs': '/nemoc',
        'sk': '/choroba',
        'nl': '/ziek',
        'pt': '/doente',
        'ro': '/bolnav',
        'hr': '/bolestan',
        'hu': '/beteg',
        'bg': '/болен',
        'uk': '/хворий',
      },
      extraAliases: ['/rapor', '/مريض'],
      params: {
        'de': '<von> [bis]',
        'en': '<from> [to]',
        'tr': '<başlangıç> [bitiş]',
        'sq': '<nga> [deri]',
        'ar': '<من> [إلى]',
      },
      descriptions: {
        'de': 'Krankmeldung senden (z. B. heute 3 Tage)',
        'en': 'Report sick leave (e.g. today 3 days)',
        'tr': 'Hastalık bildir (örn. bugün 3 gün)',
        'sq': 'Raporto sëmundje (p.sh. sot 3 ditë)',
        'ar': 'إبلاغ عن مرض (مثال: اليوم 3 أيام)',
      },
      icon: Icons.local_hospital_rounded,
      color: Color(0xFFEF4444),
    ),
    WorkSlashCommand(
      id: 'doctor',
      triggers: {
        'de': '/arzt',
        'en': '/doctor',
        'tr': '/doktor',
        'sq': '/mjek',
        'ar': '/طبيب',
        'fr': '/medecin',
        'es': '/medico',
        'it': '/medico',
        'pl': '/lekarz',
        'cs': '/lekar',
        'sk': '/lekar',
        'nl': '/arts',
        'pt': '/medico',
        'ro': '/medic',
        'hr': '/lijecnik',
        'hu': '/orvos',
        'bg': '/лекар',
        'uk': '/лікар',
      },
      params: {
        'de': '<Datum> [Stunden]',
        'en': '<date> [hours]',
        'tr': '<tarih> [saat]',
        'sq': '<data> [orë]',
        'ar': '<التاريخ> [ساعات]',
      },
      descriptions: {
        'de': 'Arztbesuch melden (z. B. morgen 2h)',
        'en': 'Report doctor visit (e.g. tomorrow 2h)',
        'tr': 'Doktor randevusu bildir (örn. yarın 2h)',
        'sq': 'Raporto vizitë te mjeku (p.sh. nesër 2h)',
        'ar': 'إبلاغ عن موعد طبيب (مثال: غداً 2h)',
      },
      icon: Icons.medical_services_rounded,
      color: Color(0xFFF59E0B),
    ),
    WorkSlashCommand(
      id: 'child_sick',
      triggers: {
        'de': '/kindkrank',
        'en': '/childsick',
        'tr': '/cocuk',
        'sq': '/femije',
        'ar': '/طفل',
      },
      extraAliases: ['/çocuk', '/fëmijë'],
      params: {
        'de': '<von> [bis]',
        'en': '<from> [to]',
        'tr': '<başlangıç> [bitiş]',
        'sq': '<nga> [deri]',
        'ar': '<من> [إلى]',
      },
      descriptions: {
        'de': 'Kind krank melden (§ 45 SGB V)',
        'en': 'Report child sick leave',
        'tr': 'Çocuk hastalık izni bildir',
        'sq': 'Raporto fëmijë të sëmurë',
        'ar': 'إجازة مرض طفل',
      },
      icon: Icons.child_care_rounded,
      color: Color(0xFFEC4899),
    ),
    WorkSlashCommand(
      id: 'special_leave',
      triggers: {
        'de': '/sonderurlaub',
        'en': '/specialleave',
        'tr': '/ozelizin',
        'sq': '/pushimspecial',
        'ar': '/إجازةخاصة',
      },
      extraAliases: ['/özelizin', '/اجازةخاصة'],
      params: {
        'de': '<von> [bis] [Grund]',
        'en': '<from> [to] [reason]',
        'tr': '<başlangıç> [bitiş]',
        'sq': '<nga> [deri]',
        'ar': '<من> [إلى]',
      },
      descriptions: {
        'de': 'Sonderurlaub beantragen (§ 616 BGB)',
        'en': 'Request special leave',
        'tr': 'Özel izin talep et',
        'sq': 'Kërko pushim special',
        'ar': 'طلب إجازة خاصة',
      },
      icon: Icons.star_rounded,
      color: Color(0xFF8B5CF6),
    ),
    WorkSlashCommand(
      id: 'leave_balance',
      triggers: {
        'de': '/resturlaub',
        'en': '/leavebalance',
        'tr': '/kalanizin',
        'sq': '/bilanc',
        'ar': '/رصيد',
      },
      extraAliases: ['/abwesenheit', '/absences'],
      params: {
        'de': '[Jahr]',
        'en': '[year]',
        'tr': '[yıl]',
        'sq': '[viti]',
        'ar': '[السنة]',
      },
      descriptions: {
        'de': 'Eigenes Urlaubs- & Abwesenheitskonto anzeigen',
        'en': 'Show remaining vacation & absences',
        'tr': 'Kalan izin günlerini ve devamsızlıkları gör',
        'sq': 'Shfaq ditët e mbetura të pushimit',
        'ar': 'عرض رصيد الإجازات المتبقي',
      },
      icon: Icons.calendar_month_rounded,
      color: Color(0xFF10B981),
      appendSpace: false,
    ),
    WorkSlashCommand(
      id: 'ai',
      triggers: {
        'de': '/ai',
        'en': '/ai',
        'tr': '/ai',
        'sq': '/ai',
        'ar': '/ai',
      },
      extraAliases: ['/ki'],
      params: {
        'de': '<Frage oder Auftrag>',
        'en': '<question or task>',
        'tr': '<soru veya görev>',
        'sq': '<pyetje ose detyrë>',
        'ar': '<سؤال أو مهمة>',
      },
      descriptions: {
        'de': 'KI-Assistent direkt fragen oder Dokument erstellen',
        'en': 'Ask AI assistant or generate a document',
        'tr': 'Yapay zeka asistanına sor veya belge oluştur',
        'sq': 'Pyet asistentin AI ose krijo dokument',
        'ar': 'اسأل المساعد الذكي أو أنشئ مستنداً',
      },
      icon: Icons.auto_awesome_rounded,
      color: Color(0xFF6366F1),
    ),
    WorkSlashCommand(
      id: 'add',
      triggers: {
        'de': '/add',
        'en': '/add',
        'tr': '/ekle',
        'sq': '/shto',
        'ar': '/إضافة',
      },
      extraAliases: ['/اضافة'],
      params: {
        'de': '<Material / Notiz>',
        'en': '<material / note>',
        'tr': '<malzeme / not>',
        'sq': '<material / shënim>',
        'ar': '<مواد / ملاحظة>',
      },
      descriptions: {
        'de': 'Eintrag, Material oder Notiz zum Auftrag speichern',
        'en': 'Save note, material or entry to project',
        'tr': 'Projeye not veya malzeme ekle',
        'sq': 'Ruaj shënim ose material në projekt',
        'ar': 'إضافة ملاحظة أو مواد للمشروع',
      },
      icon: Icons.add_circle_outline_rounded,
      color: Color(0xFF14B8A6),
      forGeneralRoom: false,
      forProjectRoom: true,
    ),
    WorkSlashCommand(
      id: 'time',
      triggers: {
        'de': '/zeit',
        'en': '/time',
        'tr': '/zaman',
        'sq': '/kohe',
        'ar': '/وقت',
      },
      extraAliases: ['/kohë'],
      params: {
        'de': 'start | pause | ende | status | report',
        'en': 'start | pause | stop | status | report',
        'tr': 'start | pause | stop | status | report',
        'sq': 'start | pause | stop | status | report',
        'ar': 'start | pause | stop | status | report',
      },
      descriptions: {
        'de': 'Arbeitszeit stempeln oder Monats-PDF anfordern',
        'en': 'Track work hours or request monthly PDF',
        'tr': 'Çalışma süresini kaydet veya aylık PDF iste',
        'sq': 'Regjistro orët e punës ose kërko PDF mujor',
        'ar': 'تسجيل وقت العمل أو طلب تقرير PDF شهري',
      },
      icon: Icons.timer_rounded,
      color: Color(0xFF2563EB),
      forGeneralRoom: false,
      forProjectRoom: true,
    ),
    WorkSlashCommand(
      id: 'export',
      triggers: {
        'de': '/export',
        'en': '/export',
        'tr': '/disaaktar',
        'sq': '/eksporto',
        'ar': '/تصدير',
      },
      extraAliases: ['/dışaaktar'],
      params: {
        'de': 'csv | xlsx | datev',
        'en': 'csv | xlsx | datev',
        'tr': 'csv | xlsx | datev',
        'sq': 'csv | xlsx | datev',
        'ar': 'csv | xlsx | datev',
      },
      descriptions: {
        'de': 'Projektdaten als CSV, Excel oder DATEV exportieren',
        'en': 'Export project data as CSV, Excel or DATEV',
        'tr': 'Proje verilerini CSV, Excel veya DATEV olarak dışa aktar',
        'sq': 'Eksporto të dhënat si CSV, Excel ose DATEV',
        'ar': 'تصدير بيانات المشروع بصيغة CSV أو Excel أو DATEV',
      },
      icon: Icons.download_rounded,
      color: Color(0xFF059669),
      forGeneralRoom: false,
      forProjectRoom: true,
    ),
    WorkSlashCommand(
      id: 'complete',
      triggers: {
        'de': '/abschliessen',
        'en': '/complete',
        'tr': '/tamamla',
        'sq': '/perfundo',
        'ar': '/إنهاء',
      },
      extraAliases: ['/abschließen', '/përfundo', '/انهاء'],
      params: {
        'de': '',
        'en': '',
        'tr': '',
        'sq': '',
        'ar': '',
      },
      descriptions: {
        'de': 'Auftrag als abgeschlossen markieren',
        'en': 'Mark order as completed',
        'tr': 'Siparişi tamamlandı olarak işaretle',
        'sq': 'Shëno porosinë si të përfunduar',
        'ar': 'تحديد الطلب كمكتمل',
      },
      icon: Icons.check_circle_outline_rounded,
      color: Color(0xFF16A34A),
      forGeneralRoom: false,
      forProjectRoom: true,
      appendSpace: false,
    ),
    WorkSlashCommand(
      id: 'help',
      triggers: {
        'de': '/hilfe',
        'en': '/help',
        'tr': '/yardim',
        'sq': '/ndihme',
        'ar': '/مساعدة',
        'fr': '/aide',
        'es': '/ayuda',
        'it': '/aiuto',
        'pl': '/pomoc',
        'cs': '/napoveda',
        'sk': '/pomoc',
        'nl': '/hulp',
        'pt': '/ajuda',
        'ro': '/ajutor',
        'hr': '/pomoc',
        'hu': '/sugo',
        'bg': '/помощ',
        'uk': '/допомога',
      },
      extraAliases: ['/yardım', '/ndihmë'],
      params: {
        'de': '',
        'en': '',
        'tr': '',
        'sq': '',
        'ar': '',
      },
      descriptions: {
        'de': 'Alle verfügbaren Adlos Work Befehle anzeigen',
        'en': 'Show all available Adlos Work commands',
        'tr': 'Mevcut tüm Adlos Work komutlarını göster',
        'sq': 'Shfaq të gjitha komandat e Adlos Work',
        'ar': 'عرض جميع أوامر Adlos Work المتاحة',
      },
      icon: Icons.help_outline_rounded,
      color: Color(0xFF64748B),
      appendSpace: false,
    ),
  ];

  /// Returns commands relevant for the room context, filtered by [rawQuery] and
  /// ordered with the most common actions first.
  static List<WorkSlashCommand> filter({
    required String rawQuery,
    required String lang,
    required bool isGeneralRoom,
  }) {
    final scoped = all.where((cmd) {
      if (isGeneralRoom) return cmd.forGeneralRoom;
      return cmd.forProjectRoom;
    }).toList();

    // In project rooms, put project-specific commands (/add, /ai, /time, /export, /complete) first.
    if (!isGeneralRoom) {
      scoped.sort((a, b) {
        final aProjOnly = a.forProjectRoom && !a.forGeneralRoom ? 0 : (a.id == 'ai' ? 1 : 2);
        final bProjOnly = b.forProjectRoom && !b.forGeneralRoom ? 0 : (b.id == 'ai' ? 1 : 2);
        return aProjOnly.compareTo(bProjOnly);
      });
    }

    return scoped.where((cmd) => cmd.matchesQuery(rawQuery, lang)).toList();
  }
}

/// Interactive slash-command picker displayed directly above [ChatInputBar]
/// whenever the user types `/` in an Adlos Work room.
class SlashCommandOverlay extends StatelessWidget {
  final String query;
  final bool isGeneralRoom;
  final ValueChanged<WorkSlashCommand> onSelect;

  const SlashCommandOverlay({
    super.key,
    required this.query,
    required this.isGeneralRoom,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final lang = appLanguageNotifier.value;
    final matches = WorkSlashCommandCatalog.filter(
      rawQuery: query,
      lang: lang,
      isGeneralRoom: isGeneralRoom,
    );
    if (matches.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ac = context.adlosColors;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      constraints: const BoxConstraints(maxHeight: 260),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            child: Row(
              children: [
                Icon(Icons.bolt_rounded, size: 15, color: ac.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tr('Adlos Work Befehle', 'Adlos Work Commands'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: ac.accent,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                Text(
                  tr('Tippen zum Einfügen', 'Tap to insert'),
                  style: TextStyle(fontSize: 11, color: ac.textFaint),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: ac.borderSubtle),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: matches.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                indent: 52,
                color: ac.borderSubtle.withValues(alpha: 0.5),
              ),
              itemBuilder: (context, index) {
                final cmd = matches[index];
                final trigger = cmd.triggerFor(lang);
                final params = cmd.paramsFor(lang);
                final desc = cmd.descriptionFor(lang);
                return InkWell(
                  onTap: () => onSelect(cmd),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: cmd.color.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(cmd.icon, size: 18, color: cmd.color),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    trigger,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  if (params.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        params,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: ac.accent,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                desc,
                                style: TextStyle(fontSize: 12, color: ac.textMuted),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
