import '../models.dart';

/// The sample people, chats, Notes, Stories and Circles that EPISTO starts
/// with on this phone. They are invented, labelled as samples in the app,
/// and nothing about them is ever sent anywhere.
abstract final class SampleWorld {
  static const people = {
    'meera': PublicAccount(id: 'meera', epistoId: 'EPI-4MRA-P1LL', username: 'meera.p', displayName: 'Meera Pillai'),
    'kai': PublicAccount(id: 'kai', epistoId: 'EPI-K41L-1N00', username: 'kailin', displayName: 'Kai Lin'),
    'rohan': PublicAccount(id: 'rohan', epistoId: 'EPI-R0HA-NDA5', username: 'rohan.d', displayName: 'Rohan Das'),
    'anaya': PublicAccount(id: 'anaya', epistoId: 'EPI-ANYA-M3N0', username: 'anaya.m', displayName: 'Anaya Menon'),
    'sofia': PublicAccount(id: 'sofia', epistoId: 'EPI-S0F1-AREY', username: 'sofiar', displayName: 'Sofia Reyes'),
    'dev': PublicAccount(id: 'dev', epistoId: 'EPI-DEVN-A1R0', username: 'devplays', displayName: 'Dev Nair'),
    'lena': PublicAccount(id: 'lena', epistoId: 'EPI-1ENA-PARK', username: 'lenaparks', displayName: 'Lena Park'),
    'arjun': PublicAccount(id: 'arjun', epistoId: 'EPI-ARJN-RA00', username: 'arjun.reads', displayName: 'Arjun Rao'),
  };

  /// People shown as online (a sample: nobody is really there).
  static const online = {'meera', 'kai', 'anaya'};
  static const closeFriends = {'meera'};

  /// Sofia has sent you a message request; Arjun a connection request.
  static const notConnected = {'sofia', 'arjun'};

  static const bios = {
    'meera': 'Reader, swimmer, occasional poet.',
    'kai': 'Maths student. Library regular.',
    'rohan': 'Back and forth between Kochi and Bengaluru.',
    'anaya': 'Moderator of Night Readers.',
    'sofia': 'Letters, ink and long train rides.',
    'dev': 'Sound and code.',
    'lena': 'Film photography.',
    'arjun': 'Reads on trains.',
  };

  static const interests = {
    'meera': ['Literature', 'Writing', 'Nature'],
    'kai': ['Science', 'Music', 'Education'],
    'rohan': ['Travel', 'Food', 'Photography'],
    'anaya': ['Literature', 'Writing', 'Art'],
    'sofia': ['Writing', 'Travel', 'Design'],
    'dev': ['Music', 'Technology', 'Gaming'],
    'lena': ['Photography', 'Film', 'Design'],
    'arjun': ['Literature', 'Travel'],
  };

  static const interestCatalog = [
    'Literature', 'Music', 'Technology', 'Art', 'Photography', 'Film', 'Gaming', 'Education', 'Science',
    'Travel', 'Writing', 'Design', 'Sports', 'Food', 'Nature', 'Fashion', 'Languages', 'Wellbeing',
  ];

  /// What sample people say back. They reply to everything, kindly.
  static const replies = [
    'Ha, yes!',
    'Tell me everything on Friday.',
    'Okay — sending the rest tonight.',
    'Same here. Talk soon?',
    'That made my evening.',
    'Wait, really? Call me later.',
  ];

  static const mediaReplies = {
    'photo': ['Oh, I love this.', 'Where was this taken?'],
    'video': ['Watched it twice!', 'Ha, the ending.'],
    'voice': ['Just listened. Agreed!', 'Your voice note made me laugh.'],
    'file': ['Got it, thank you.', 'Reading it tonight.'],
  };

  /// What they send back when you send a sticker: one of EPISTO's own.
  static const stickerReplies = ['haha', 'yay', 'okay', 'wow', 'thanks', 'hi'];

  static PublicAccount person(String id, PublicAccount me) => id == 'me' ? me : (people[id] ?? me);

  static Member member(PublicAccount me, String id, {String role = 'member', int seq = 0}) =>
      Member(account: person(id, me), role: role, state: 'active', deliveredSeq: seq, readSeq: seq);

  static Conversation conversation(String id, String type, List<Member> members,
          {String? title, String state = 'active', String myRole = 'member', required DateTime createdAt}) =>
      Conversation(
        id: id,
        type: type,
        title: title,
        description: '',
        lastSeq: 0,
        lastMessageAt: null,
        lastSenderId: null,
        unread: 0,
        members: members,
        myRole: myRole,
        myState: state,
        myReadSeq: 0,
        archived: false,
        mutedUntil: null,
        disappearSeconds: null,
        createdAt: createdAt,
      );

  static ChatMessage text(String convId, int seq, String from, String body, DateTime at) => ChatMessage(
        id: '$convId-$seq',
        conversationId: convId,
        seq: seq,
        senderId: from,
        clientMsgId: 'seed-$convId-$seq',
        kind: 'application',
        scheme: 'dev-plain-v0',
        body: MessageBody(kind: 'text', text: body),
        createdAt: at,
        deleted: false,
      );

  /// Chats with their messages. Unread counts are applied by the caller.
  static List<({Conversation conversation, List<ChatMessage> messages, int unread})> chats(PublicAccount me, DateTime now) {
    DateTime ago(Duration d) => now.subtract(d);
    Member m(String id, {String role = 'member', int seq = 0}) => member(me, id, role: role, seq: seq);
    List<ChatMessage> thread(String convId, List<(String, String, Duration)> lines) => [
          for (var i = 0; i < lines.length; i++) text(convId, i + 1, lines[i].$1, lines[i].$2, ago(lines[i].$3)),
        ];
    final created = ago(const Duration(days: 30));
    return [
      (
        conversation: conversation('c-meera', 'direct', [m('me', seq: 6), m('meera', seq: 4)], createdAt: created),
        messages: thread('c-meera', [
          ('meera', 'Are you coming to the reading on Friday?', const Duration(minutes: 52)),
          ('me', 'Yes! Bringing Kai too.', const Duration(minutes: 51)),
          ('meera', 'Perfect. I’ll save two seats near the window.', const Duration(minutes: 50)),
          ('me', 'You’re the best.', const Duration(minutes: 49)),
          ('meera', 'The beach this morning was unreal.', const Duration(minutes: 3)),
          ('meera', 'Sending the photos tonight.', const Duration(minutes: 2)),
        ]),
        unread: 2,
      ),
      (
        conversation: conversation(
          'c-night',
          'group',
          [m('me', role: 'owner', seq: 3), m('anaya', role: 'admin', seq: 3), m('meera', seq: 3), m('dev', seq: 2)],
          title: 'Night Readers',
          myRole: 'owner',
          createdAt: created,
        ),
        messages: thread('c-night', [
          ('anaya', 'Mrs Dalloway this month. Who’s in?', const Duration(hours: 5)),
          ('dev', 'In. The Penguin edition has great footnotes.', const Duration(hours: 4)),
          ('me', 'In!', const Duration(hours: 3)),
          ('anaya', 'Chapter six tonight?', const Duration(minutes: 40)),
        ]),
        unread: 1,
      ),
      (
        conversation: conversation('c-rohan', 'direct', [m('me', seq: 2), m('rohan', seq: 2)], createdAt: created),
        messages: thread('c-rohan', [
          ('rohan', 'Back in Kochi for the week', const Duration(hours: 3)),
          ('me', 'Tea at the usual place?', const Duration(hours: 2)),
        ]),
        unread: 0,
      ),
      (
        conversation: conversation('c-kai', 'direct', [m('me', seq: 2), m('kai', seq: 2)], createdAt: created),
        messages: thread('c-kai', [
          ('kai', 'Exam week. Wish me luck', const Duration(days: 1, hours: 2)),
          ('me', 'You’ve got this. See you Saturday', const Duration(days: 1)),
        ]),
        unread: 0,
      ),
      (
        conversation: conversation('c-sofia', 'direct', [m('me'), m('sofia', seq: 1)], state: 'request', createdAt: created),
        messages: thread('c-sofia', [('sofia', 'Hi! Loved your post in Night Readers.', const Duration(minutes: 20))]),
        unread: 1,
      ),
    ];
  }

  static List<NoteItem> notes(PublicAccount me, DateTime now) {
    NoteItem note(String id, String text, {String? prompt, Duration ago = const Duration(hours: 1)}) => NoteItem(
          owner: person(id, me),
          isMe: false,
          note: Note(id: 'n-$id', ownerId: id, text: text, prompt: prompt, audience: 'connections', createdAt: now.subtract(ago)),
        );
    return [
      note('meera', 'Reading Rilke', prompt: 'reading'),
      note('kai', 'Exam week'),
      note('rohan', 'Back in Kochi', ago: const Duration(hours: 5)),
      note('anaya', 'Woolf, again', prompt: 'reading', ago: const Duration(hours: 7)),
    ];
  }

  /// Stories from sample people, made fresh (they last 24 hours like any Story).
  static List<Story> stories(DateTime now) {
    Story story(String owner, String id, String text, String bg, {String font = 'serif', Duration ago = const Duration(hours: 2), StoryPoll? poll}) {
      final at = now.subtract(ago);
      return Story(
        id: '$id-${now.millisecondsSinceEpoch}',
        ownerId: owner,
        kind: 'text',
        text: text,
        background: bg,
        font: font,
        audience: 'shared',
        createdAt: at,
        expiresAt: at.add(const Duration(hours: 24)),
        viewed: false,
        poll: poll,
      );
    }

    return [
      story('meera', 's1', 'Low tide, high spirits.', 'dusk'),
      story('meera', 's2', 'Finished the book. The last page made me call my sister.', 'ink', ago: const Duration(hours: 1)),
      story('meera', 's3', 'Swim before sunrise?', 'moss',
          font: 'sans', ago: const Duration(minutes: 12), poll: const StoryPoll(question: 'Swim before sunrise?', options: ['Yes, obviously', 'Coffee first'])),
      story('kai', 's4', 'Library, hour six. Send snacks.', 'sand', font: 'sans', ago: const Duration(hours: 4)),
      story('anaya', 's5', '“Life; London; this moment of June.”', 'ivory', ago: const Duration(hours: 9)),
    ];
  }

  static List<Circle> circles() => const [
        Circle(
          id: 'circ-night',
          slug: 'night-readers',
          name: 'Night Readers',
          description: 'Slow books, read together. One novel a month, a voice room on Fridays.',
          visibility: 'public',
          memberCount: 1284,
          interests: ['Literature'],
          myRole: 'member',
          myState: 'active',
          channels: [
            CircleChannel(id: 'ch-ann', name: 'announcements', kind: 'announcements'),
            CircleChannel(id: 'ch-gen', name: 'general', kind: 'discussion'),
          ],
        ),
        Circle(
          id: 'circ-film',
          slug: 'film-grain-club',
          name: 'Film Grain Club',
          description: 'Analog photography and the films that shaped it.',
          visibility: 'public',
          memberCount: 642,
          interests: ['Film', 'Photography'],
          channels: [CircleChannel(id: 'ch-film', name: 'general', kind: 'discussion')],
          reasons: ['Matches your interest in Film'],
        ),
        Circle(
          id: 'circ-synth',
          slug: 'bedroom-synths',
          name: 'Bedroom Synths',
          description: 'Small studios, big sounds. Share a loop, get kind feedback.',
          visibility: 'public',
          memberCount: 318,
          interests: ['Music', 'Technology'],
          channels: [CircleChannel(id: 'ch-synth', name: 'general', kind: 'discussion')],
          reasons: ['Matches your interest in Music'],
        ),
      ];

  static List<CirclePost> posts(PublicAccount me, DateTime now) {
    CirclePost post(String id, String channel, String author, String body, Duration ago, {int replies = 0, int hearts = 0, bool pinned = false}) =>
        CirclePost(
          id: id,
          channelId: channel,
          author: person(author, me),
          body: body,
          createdAt: now.subtract(ago),
          replyCount: replies,
          reactions: hearts == 0 ? const [] : [Reaction(emoji: '♥', count: hearts, mine: false)],
          pinned: pinned,
          deleted: false,
        );
    return [
      post('p1', 'ch-ann', 'anaya', 'This month we read Mrs Dalloway. Friday’s voice room covers the first half — spoilers welcome after 8.',
          const Duration(hours: 2),
          replies: 18, hearts: 42, pinned: true),
      post('p2', 'ch-gen', 'dev', 'Anyone else reading the Penguin edition? The footnotes are a second book.', const Duration(minutes: 20),
          replies: 6, hearts: 9),
      post('p3', 'ch-gen', 'lena', 'Started a shared reading list — add anything you loved this year.', const Duration(hours: 1), replies: 11, hearts: 15),
      post('p4', 'ch-film', 'lena', 'Shot my first roll of Portra this weekend. Scans soon!', const Duration(hours: 6), replies: 4, hearts: 21),
      post('p5', 'ch-synth', 'dev', 'Tonight’s loop: four chords, one very patient arpeggiator.', const Duration(hours: 3), replies: 3, hearts: 12),
    ];
  }

  static List<CallRecord> calls(DateTime now) => [
        CallRecord(id: 'call1', conversationId: 'c-meera', kind: 'video', state: 'ended', createdAt: now.subtract(const Duration(hours: 20)), initiatorId: 'meera', missed: false),
        CallRecord(id: 'call2', conversationId: 'c-kai', kind: 'voice', state: 'ended', createdAt: now.subtract(const Duration(days: 2)), initiatorId: 'kai', missed: true),
      ];
}
