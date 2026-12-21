import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/youtube/stream_extractor.dart';
import '../queue/queue_controller.dart';
import '../settings/settings_controller.dart';

/// State for the TV YouTube search modal. `karaokeOnly` defaults to `true`.
@immutable
class SearchState {
  const SearchState({
    this.query = '',
    this.karaokeOnly = true,
    this.isLoading = false,
    this.results = const <YoutubeTrack>[],
    this.errorMessage,
    this.hasSearched = false,
  });

  final String query;
  final bool karaokeOnly;
  final bool isLoading;
  final List<YoutubeTrack> results;
  final String? errorMessage;
  final bool hasSearched;

  SearchState copyWith({
    String? query,
    bool? karaokeOnly,
    bool? isLoading,
    List<YoutubeTrack>? results,
    String? errorMessage,
    bool? hasSearched,
    bool clearError = false,
  }) {
    return SearchState(
      query: query ?? this.query,
      karaokeOnly: karaokeOnly ?? this.karaokeOnly,
      isLoading: isLoading ?? this.isLoading,
      results: results ?? this.results,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      hasSearched: hasSearched ?? this.hasSearched,
    );
  }
}

final searchControllerProvider =
    NotifierProvider<SearchController, SearchState>(SearchController.new);

class SearchController extends Notifier<SearchState> {
  int _searchGeneration = 0;

  @override
  SearchState build() => SearchState(
        karaokeOnly: ref.read(appSettingsProvider).defaultKaraokeSearch,
      );

  Future<void> search(String query) async {
    final String trimmed = query.trim();
    if (trimmed.isEmpty) {
      _searchGeneration++;
      state = state.copyWith(
        query: '',
        isLoading: false,
        results: const <YoutubeTrack>[],
        hasSearched: false,
        clearError: true,
      );
      return;
    }

    final int generation = ++_searchGeneration;
    state = state.copyWith(
      query: trimmed,
      isLoading: true,
      hasSearched: true,
      clearError: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      final List<YoutubeTrack> tracks = await extractor.search(
        trimmed,
        karaokeOnly: state.karaokeOnly,
      );
      if (generation != _searchGeneration) return;
      state = state.copyWith(
        isLoading: false,
        results: List<YoutubeTrack>.unmodifiable(tracks),
      );
    } catch (e, st) {
      if (generation != _searchGeneration) return;
      state = state.copyWith(
        isLoading: false,
        results: const <YoutubeTrack>[],
        errorMessage: toUserFacingErrorMessage(
          e,
          fallback: 'YouTube search failed. Please try again.',
          stackTrace: st,
        ),
      );
    }
  }

  void setKaraokeOnly(bool karaokeOnly) {
    if (state.karaokeOnly == karaokeOnly) return;
    state = state.copyWith(karaokeOnly: karaokeOnly);
  }

  Future<void> toggleKaraokeOnly() async {
    final bool next = !state.karaokeOnly;
    state = state.copyWith(karaokeOnly: next);
    if (state.query.trim().isNotEmpty) {
      await search(state.query);
    }
  }

  void clearResults() {
    _searchGeneration++;
    state = SearchState(karaokeOnly: state.karaokeOnly);
  }
}
