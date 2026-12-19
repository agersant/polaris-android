import 'dart:math';

import 'package:animations/animations.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/ui/startup/connect.dart';
import 'package:polaris/ui/startup/login.dart';
import 'package:provider/provider.dart';

enum StartupState {
  reconnecting,
  connect,
  login,
}

// Size of the logo on the pre-Android 12 splash screen (res/drawable/splash_screen_polaris_logo.xml).
const _splashLogoWidth = 148.75;
const _logoAspectRatio = 595 / 411;

class StartupPage extends StatefulWidget {
  const StartupPage({super.key});

  @override
  State<StartupPage> createState() => _StartupPageState();
}

class _StartupPageState extends State<StartupPage> {
  final Widget _logo = SvgPicture.asset('assets/images/logo.svg', semanticsLabel: 'Polaris logo');

  // The first frame draws the logo where the splash screen had it, centered, then slides it into place.
  bool _introDone = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _introDone = true);
      }
    });
  }

  StartupState _computeState(connection.State connectionState, authentication.State authenticationState) {
    switch (connectionState) {
      case connection.State.reconnecting:
        return StartupState.reconnecting;
      case connection.State.disconnected:
      case connection.State.connecting:
        return StartupState.connect;
      case connection.State.connected:
      case connection.State.offlineMode:
        switch (authenticationState) {
          case authentication.State.reauthenticating:
            return StartupState.reconnecting;
          case authentication.State.authenticating:
          case authentication.State.unauthenticated:
          case authentication.State.authenticated:
            return StartupState.login;
        }
    }
  }

  Widget _buildWidgetForState(StartupState state) {
    switch (state) {
      case StartupState.reconnecting:
        return const CircularProgressIndicator();
      case StartupState.connect:
        return const ConnectForm();
      case StartupState.login:
        return const LoginForm();
    }
  }

  Widget _buildContent() {
    return Consumer2<connection.Manager, authentication.Manager>(
      builder: (context, connectionManager, authenticationManager, child) {
        final state = _computeState(connectionManager.state, authenticationManager.state);
        final widget = _buildWidgetForState(state);
        return PageTransitionSwitcher(
            reverse: state == StartupState.connect,
            transitionBuilder: (
              Widget child,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
            ) {
              return SharedAxisTransition(
                animation: animation,
                secondaryAnimation: secondaryAnimation,
                transitionType: SharedAxisTransitionType.horizontal,
                // animations 3 looks up its default fill in the material_ui theme, which is not the
                // app's theme, so it paints a light panel in dark mode.
                fillColor: Theme.of(context).scaffoldBackgroundColor,
                child: child,
              );
            },
            child: widget);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: OrientationBuilder(builder: (context, orientation) {
      if (orientation == Orientation.landscape) {
        return _buildLandscape();
      }
      return Consumer2<connection.Manager, authentication.Manager>(
        builder: (context, connectionManager, authenticationManager, child) {
          final state = _computeState(connectionManager.state, authenticationManager.state);
          // Stay centered, like the splash screen, while reconnecting to a saved server.
          final centered = !_introDone || state == StartupState.reconnecting;
          return LayoutBuilder(builder: (context, constraints) => _buildPortrait(constraints, centered));
        },
      );
    }));
  }

  // Same proportions as the landscape Flex layout: 40 space, 50 logo, 20 space, 100 content, 40 space.
  Widget _buildPortrait(BoxConstraints constraints, bool centered) {
    const duration = Duration(milliseconds: 450);
    const curve = Curves.easeInOutCubic;
    const horizontalPadding = 48.0;
    final height = constraints.maxHeight;
    final width = constraints.maxWidth;
    final unit = height / 250;

    final placedLogoWidth = min(width - 2 * horizontalPadding, 50 * unit * _logoAspectRatio);
    final logoWidth = centered ? _splashLogoWidth : placedLogoWidth;
    final logoHeight = logoWidth / _logoAspectRatio;
    final logoCenterY = centered ? height / 2 : 65 * unit;

    return Stack(
      children: [
        AnimatedPositioned(
          duration: duration,
          curve: curve,
          left: (width - logoWidth) / 2,
          top: logoCenterY - logoHeight / 2,
          width: logoWidth,
          height: logoHeight,
          child: _logo,
        ),
        Positioned(
          left: horizontalPadding,
          right: horizontalPadding,
          top: 110 * unit,
          height: 100 * unit,
          child: AnimatedOpacity(
            duration: duration,
            curve: curve,
            opacity: centered ? 0 : 1,
            child: IntrinsicHeight(child: _buildContent()),
          ),
        ),
        if (centered && _introDone)
          Positioned(
            left: 0,
            right: 0,
            top: height / 2 + logoHeight / 2 + 32,
            child: const Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }

  Widget _buildLandscape() {
    return Flex(
      direction: Axis.horizontal,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Spacer(flex: 40),
        Expanded(flex: 50, child: _logo),
        const Spacer(flex: 20),
        Expanded(
          flex: 100,
          child: IntrinsicHeight(child: _buildContent()),
        ),
        const Spacer(flex: 40),
      ],
    );
  }
}
