import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/auth/auth_service.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/user/domain/auth_state.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-user/workspace.pbenum.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'splash_bloc.freezed.dart';

class SplashBloc extends Bloc<SplashEvent, SplashState> {
  SplashBloc() : super(SplashState.initial()) {
    on<SplashEvent>((event, emit) => event.map(getUser: (_) => _getUser(emit)));
  }

  bool _openingProfile = false;

  Future<void> _getUser(Emitter<SplashState> emit) async {
    if (_openingProfile) {
      return;
    }

    _openingProfile = true;
    try {
      emit(state.copyWith(auth: const AuthState.initial()));
      final authService = getIt<AuthService>();
      final response = await authService.getUser();
      final currentAuth =
          response.fold(AuthState.authenticated, AuthState.unauthenticated);
      final needsLocalProfile = FlowyRunner.isLocalOnly &&
          response.fold(
            (profile) => profile.userAuthType != AuthTypePB.Local,
            (error) => error.code == ErrorCode.RecordNotFound,
          );
      final auth = needsLocalProfile
          ? await _openLocalProfile(authService)
          : currentAuth;
      if (auth != null && !emit.isDone) {
        emit(state.copyWith(auth: auth));
      }
    } finally {
      _openingProfile = false;
    }
  }

  Future<AuthState?> _openLocalProfile(AuthService authService) async {
    final profile = await UserBackendService.getAnonUser();
    if (profile.isSuccess) {
      final restored = await UserBackendService.openAnonUser();
      if (restored.isFailure) {
        return AuthState.unauthenticated(restored.getFailure());
      }
      // Reload the workspace managers with the restored session.
      await runAppFlowy();
      return null;
    }

    final error = profile.getFailure();
    if (error.code != ErrorCode.RecordNotFound) {
      return AuthState.unauthenticated(error);
    }

    final created = await authService.signUpAsGuest();
    return created.fold(AuthState.authenticated, AuthState.unauthenticated);
  }
}

@freezed
class SplashEvent with _$SplashEvent {
  const factory SplashEvent.getUser() = _GetUser;
}

@freezed
class SplashState with _$SplashState {
  const factory SplashState({
    required AuthState auth,
  }) = _SplashState;

  factory SplashState.initial() => const SplashState(
        auth: AuthState.initial(),
      );
}
