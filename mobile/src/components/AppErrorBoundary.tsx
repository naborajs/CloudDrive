import React from 'react';
import { Pressable, ScrollView, Share, StyleSheet, Text, View } from 'react-native';
import { redactSensitiveText } from '../lib/securityHardening';

interface State {
  hasError: boolean;
  message: string;
}

export class AppErrorBoundary extends React.Component<{ children: React.ReactNode }, State> {
  state: State = { hasError: false, message: '' };

  static getDerivedStateFromError(error: Error): State {
    return {
      hasError: true,
      message: redactSensitiveText(error?.message || 'Unexpected rendering error.'),
    };
  }

  componentDidCatch(error: Error): void {
    // Keep sanitized message only; never print credentials or tokens.
    void error;
  }

  private handleReset = () => {
    this.setState({ hasError: false, message: '' });
  };

  private handleShareDiag = () => {
    const body = `NS Cloud Drive Recovery Report\nTime: ${new Date().toISOString()}\nError: ${this.state.message || 'Unknown'}`;
    Share.share({ message: body }).catch(() => {});
  };

  render() {
    if (!this.state.hasError) return this.props.children;
    return (
      <View style={styles.root}>
        <ScrollView contentContainerStyle={styles.card}>
          <Text style={styles.title}>Recovered from an unexpected error</Text>
          <Text style={styles.sub}>
            Your saved connections, theme, and cloud files are safe. Tap Try Again to reload the screen.
          </Text>
          <View style={styles.errBox}>
            <Text style={styles.errText}>{this.state.message || 'Unknown error'}</Text>
          </View>
          <Pressable onPress={this.handleReset} style={styles.primaryBtn}>
            <Text style={styles.primaryText}>Try Again</Text>
          </Pressable>
          <Pressable onPress={this.handleShareDiag} style={styles.secondaryBtn}>
            <Text style={styles.secondaryText}>Share Safe Diagnostic</Text>
          </Pressable>
        </ScrollView>
      </View>
    );
  }
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: '#101828', justifyContent: 'center', padding: 22 },
  card: { gap: 14, justifyContent: 'center', flexGrow: 1 },
  title: { color: '#F9FAFB', fontSize: 21, fontWeight: '700' },
  sub: { color: '#9CA3AF', fontSize: 14, lineHeight: 20 },
  errBox: { backgroundColor: '#1F2937', borderRadius: 12, padding: 14, borderWidth: 1, borderColor: '#374151' },
  errText: { color: '#FCA5A5', fontSize: 12.5, fontFamily: 'monospace' },
  primaryBtn: { backgroundColor: '#2563EB', borderRadius: 12, paddingVertical: 13, alignItems: 'center' },
  primaryText: { color: '#FFFFFF', fontSize: 14.5, fontWeight: '700' },
  secondaryBtn: { backgroundColor: '#1F2937', borderRadius: 12, paddingVertical: 12, alignItems: 'center', borderWidth: 1, borderColor: '#374151' },
  secondaryText: { color: '#E5E7EB', fontSize: 13.5, fontWeight: '600' },
});
